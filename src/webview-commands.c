//   ____  __   __        ______        __
//  / __ \/ /__/ /__ ___ /_  __/__ ____/ /
// / /_/ / / _  / -_|_-<_ / / / -_) __/ _ \
// \____/_/\_,_/\__/___(@)_/  \__/\__/_// /
//  ~~~ oldes.huhuman at gmail.com ~~~ /_/
//
// SPDX-License-Identifier: MIT
// =============================================================================
// Rebol/WebView extension - command implementations
// =============================================================================
//
// Threading model (all platforms): every window lives on the interpreter
// thread. The device in webview-device.c pumps the native event loop
// whenever the script is in WAIT, and the commands below call webview_*
// directly - there is no extra thread and nothing to marshal or copy.
// See webview-pump.h for the per-platform backends.

#include "gen-webview.h"
#include "webview-ext.h"
#include "webview-pump.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdint.h>

#define ARG_Is_WebView(n)     FRM_IS_HANDLE(n, Handle_WebView)
#define ARG_WebView(n)        Arg_WebView(frm, n)
#define ARG_String(n)         (char*)(((REBSER*)(RXA_ARG(frm, n).series))->data) + RXA_INDEX(frm, n)


// The context is owned by the extension (see WebViewHandle_free); the handle's
// data is only a pointer to it. NULL when the handle was released.
#define HOB_WebView_Slot(hob) (*(reb_webview_context**)HOB_DATA(hob))
#define HOB_WebView(hob)      ((hob) ? HOB_WebView_Slot(hob) : NULL)

static reb_webview_context *Arg_WebView(RXIFRM *frm, int n) {
    if (!ARG_Is_WebView(n)) return NULL;
    return HOB_WebView(RXA_HANDLE_CONTEXT(frm, n));
}

int WebViewHandle_mold(REBHOB *hob, REBSER *str) {
    int len = 0;
    if (!str) return 0;
    SERIES_TAIL(str) = 0;
    APPEND_STRING(str, "0#%lx", (unsigned long)(uintptr_t)HOB_WebView(hob));
    return len;
}


// JS -> Rebol calls ////////////////////////////////////////////////////
// Called for window.<name>(...) of a name bound with `bind`. Runs inside the
// pump, so the call is only queued (as a `custom` event); Rebol reads it from
// the handle's `calls` and answers with `reply`. A call which cannot be
// queued is rejected at once, so the JS promise does not wait forever.
static void on_call(const char *id, const char *req, void *arg) {
    WVBIND *b = (WVBIND*)arg;
    reb_webview_context *wc = b->wc;

    if (wc->closed || !wc->w) return;   // being destroyed - nobody to answer
    if (b->escape) {
        // An interrupt, not a call: it must work while Rebol is busy (the
        // windows are pumped also during evaluation), so it is not queued.
        // This runs on the interpreter thread, between two evaluation steps,
        // so the evaluation halts at its next signal check.
        RL_ESCAPE(0);
        webview_return(wc->w, id, 0, "null");
        return;
    }
    if (!WebView_Queue_Call(wc->hob, b->name, id, req))
        webview_return(wc->w, id, 1, "\"WebView: the call could not be queued\"");
}

// Appends a C string to a block as a Rebol string.
static void Append_Text(REBSER *blk, const char *s) {
    REBLEN  len = (REBLEN)strlen(s);
    REBSER *str = (REBSER*)RL_MAKE_STRING(len, FALSE);
    const REBYTE *p;
    RXIARG  val;

    memcpy(SERIES_DATA(str), s, len);
    SERIES_TAIL(str) = len;
    SERIES_DATA(str)[len] = 0;
    for (p = (const REBYTE*)s; *p; p++) {
        if (*p & 0x80) { UTF8_SERIES(str); break; }  // not only ASCII
    }
    CLEARS(&val);
    val.series = str;
    val.index  = 0;
    RL_SET_VALUE(blk, SERIES_TAIL(blk), val, RXT_STRING);
}


// Text commands ////////////////////////////////////////////////////////
// One code path for the commands that take a string. The string is used
// at once on the right thread, so it does not have to be copied.
enum { WV_EVAL, WV_NAVIGATE, WV_TITLE, WV_HTML, WV_INIT };

static int wv_text(reb_webview_context *wc, int op, const char *s) {
    if (!wc || !wc->w || wc->closed) return 0;
    switch (op) {
    case WV_EVAL:     webview_eval(wc->w, s);      break;
    case WV_NAVIGATE: webview_navigate(wc->w, s);  break;
    case WV_TITLE:    webview_set_title(wc->w, s); break;
    case WV_HTML:     webview_set_html(wc->w, s);  break;
    case WV_INIT:     webview_init(wc->w, s);      break;
    }
    return 1;
}


// Doorbell port actors /////////////////////////////////////////////////
// The three actors of the `webview` scheme (defined in the module's own
// mezzanine, the only caller). Each hands the port's request to the
// device's command table, so a failure means the device refused.
static const REBYTE* ERR_NO_DEVICE     = (const REBYTE*)"WebView device is not registered!";
static const REBYTE* ERR_NO_PORT_STATE = (const REBYTE*)"Not a usable port!";
static const REBYTE* ERR_DEVICE_FAIL   = (const REBYTE*)"WebView device command failed!";
static const REBYTE* ERR_NO_BLOCK      = (const REBYTE*)"Failed to allocate the event block!";

// A port's state field is where the host keeps the device request; this is
// the only way an extension can reach the device it registered. Id 0 is
// the system device, so it must never reach RL_PORT_STATE.
#define WEBVIEW_DEV_REQ(n) RL_PORT_STATE(RXA_PORT(frm, n), (REBCNT)Webview_Dev_Id)
#define CHECK_DEVICE() if (Webview_Dev_Id <= 0) RETURN_ERROR(ERR_NO_DEVICE)


// Handle spec callbacks ////////////////////////////////////////////////

// Runs inside the GC: no native call may happen here (see WebView_Bury).
int WebViewHandle_free(void* hndl) {
    REBHOB *hob;
    reb_webview_context *ctx;

    if (!hndl) return 0;
    hob = (REBHOB *)hndl;

    UNMARK_HOB(hob);
    ctx = HOB_WebView(hob);
    debug_print("release webview: %p is referenced: %i\n", (void*)ctx, IS_MARK_HOB(hob) != 0);
    if (!ctx) return 0;
    HOB_WebView_Slot(hob) = NULL;
    WebView_Purge_Events(hob);       // queued events must not name a dead handle
    WebView_Bury(ctx);               // destroyed at the next poll, not here
    return 0;
}

int WebViewHandle_get_path(REBHOB *hob, REBCNT word, REBCNT *type, RXIARG *arg) {
    reb_webview_context *wc = HOB_WebView(hob);
    word = RL_FIND_WORD(Webview_arg_words, word);
    switch (word) {
    case W_WEBVIEW_ARG_CLOSED:
        *type = RXT_LOGIC;
        arg->int32a = (!wc || wc->closed);   // no context: released
        break;
    case W_WEBVIEW_ARG_CALLS:
        if (!hob->series) return PE_NONE;
        *type = RXT_BLOCK;                   // the block itself, so it can be taken from
        arg->series = hob->series;
        arg->index  = 0;
        break;
    default:
        return PE_BAD_SELECT;
    }
    return PE_USE;
}
int WebViewHandle_set_path(REBHOB *hob, REBCNT word, REBCNT *type, RXIARG *arg) {
    word = RL_FIND_WORD(Webview_arg_words, word);
    switch (word) {
    default:
        return PE_BAD_SET;
    }
    return PE_OK;
}


// Commands /////////////////////////////////////////////////////////////

COMMAND cmd_webview_version(RXIFRM *frm, void *ctx) {
    const webview_version_info_t *info = webview_version();

    RXA_TYPE(frm, 1) = RXT_TUPLE;
    RXA_TUPLE(frm, 1)[0] = (info->version.major) & 0xFF;
    RXA_TUPLE(frm, 1)[1] = (info->version.minor) & 0xFF;
    RXA_TUPLE(frm, 1)[2] =  info->version.patch  & 0xFF;
    RXA_TUPLE_LEN(frm, 1) = 3;

    return RXR_VALUE;
}

COMMAND cmd_webview_create(RXIFRM *frm, void *ctx) {

    REBHOB *hob = RL_MAKE_HANDLE_CONTEXT(Handle_WebView);
    reb_webview_context *wc;
    if (!hob) return RXR_FALSE;

    wc = (reb_webview_context*)calloc(1, sizeof(reb_webview_context));
    if (!wc) return RXR_FALSE;
    wc->debug = RXA_REF(frm, 1);
    wc->hob   = hob;     // the source of the events about this window

    // Must run on the interpreter thread (Cocoa/GTK/WebView2 requirement).
    if (!WebView_Pump_Create(wc)) {
        free(wc);        // nothing native holds it yet
        return RXR_FALSE;
    }
    HOB_WebView_Slot(hob) = wc;
    // Calls of bound JS functions waiting for Rebol (see `calls`). Kept
    // in the hob's series, so the GC marks it for as long as the handle lives.
    hob->series = (REBSER*)RL_MAKE_BLOCK(8);

    RXA_HANDLE(frm, 1)       = hob;
    RXA_HANDLE_TYPE(frm, 1)  = hob->sym;
    RXA_HANDLE_FLAGS(frm, 1) = hob->flags;
    RXA_TYPE(frm, 1) = RXT_HANDLE;

    return RXR_VALUE;
}

COMMAND cmd_webview_eval(RXIFRM *frm, void *ctx) {
    reb_webview_context *wc = ARG_WebView(1);
    char *str = ARG_String(2);
    if (!wv_text(wc, WV_EVAL, str)) return RXR_FALSE;
    return RXR_UNSET;
}

COMMAND cmd_webview_set_title(RXIFRM *frm, void *ctx) {
    reb_webview_context *wc = ARG_WebView(1);
    char *str = ARG_String(2);
    if (!wv_text(wc, WV_TITLE, str)) return RXR_FALSE;
    return RXR_UNSET;
}

COMMAND cmd_webview_set_size(RXIFRM *frm, void *ctx) {
    reb_webview_context *wc = ARG_WebView(1);
    if (!wc || !wc->w || wc->closed) return RXR_FALSE;

    wc->width  = (int)RXA_PAIR(frm, 2).x;
    wc->height = (int)RXA_PAIR(frm, 2).y;
    wc->hint   = (webview_hint_t)RXA_INT32(frm,3);

    webview_set_size(wc->w, wc->width, wc->height, wc->hint);

    return RXR_UNSET;
}

COMMAND cmd_webview_set_html(RXIFRM *frm, void *ctx) {
    reb_webview_context *wc = ARG_WebView(1);
    char *str = ARG_String(2);
    if (!wv_text(wc, WV_HTML, str)) return RXR_FALSE;
    return RXR_UNSET;
}

COMMAND cmd_webview_navigate(RXIFRM *frm, void *ctx) {
    reb_webview_context *wc = ARG_WebView(1);
    char *str = ARG_String(2);
    if (!wv_text(wc, WV_NAVIGATE, str)) return RXR_FALSE;
    return RXR_UNSET;
}

COMMAND cmd_webview_init(RXIFRM *frm, void *ctx) {
    reb_webview_context *wc = ARG_WebView(1);
    char *str = ARG_String(2);
    if (!wv_text(wc, WV_INIT, str)) return RXR_FALSE;
    return RXR_UNSET;
}

COMMAND cmd_webview_bind(RXIFRM *frm, void *ctx) {
    reb_webview_context *wc = ARG_WebView(1);
    WVBIND *b;

    if (!wc || !wc->w || wc->closed) return RXR_FALSE;
    b = (WVBIND*)calloc(1, sizeof(WVBIND));
    if (!b) return RXR_FALSE;
    b->wc     = wc;
    b->escape = RXA_REF(frm, 3);
    b->name = (char*)malloc(strlen(ARG_String(2)) + 1);
    if (b->name) strcpy(b->name, ARG_String(2));
    // Refused also for a name bound already.
    if (!b->name || webview_bind(wc->w, b->name, on_call, b) != WEBVIEW_ERROR_OK) {
        free(b->name);
        free(b);
        return RXR_FALSE;
    }
    b->next = wc->bindings;
    wc->bindings = b;
    return RXR_TRUE;
}

COMMAND cmd_webview_reply(RXIFRM *frm, void *ctx) {
    reb_webview_context *wc = ARG_WebView(1);
    if (!wc || !wc->w || wc->closed) return RXR_FALSE;
    return webview_return(wc->w, ARG_String(2), RXA_REF(frm, 4) ? 1 : 0, ARG_String(3))
        == WEBVIEW_ERROR_OK ? RXR_TRUE : RXR_FALSE;
}

COMMAND cmd_webview_close(RXIFRM *frm, void *ctx) {
    reb_webview_context *wc = ARG_WebView(1);
    if (!wc || !wc->w) return RXR_FALSE;

    WebView_Pump_Destroy(wc);
    return RXR_TRUE;
}

// Keyboard focus into the page. The focus webview sets when creating the
// window may be lost when a page loads, so a script calls this once its page
// is ready.
COMMAND cmd_webview_focus(RXIFRM *frm, void *ctx) {
    reb_webview_context *wc = ARG_WebView(1);
    if (!wc || !wc->w || wc->closed) return RXR_FALSE;
    WebView_Pump_Focus(wc);
    return RXR_TRUE;
}

// Attaches a port to the device (the doorbell).
COMMAND cmd_webview_doorbell_open(RXIFRM *frm, void *ctx) {
    REBREQ *req;
    CHECK_DEVICE();
    req = WEBVIEW_DEV_REQ(1);
    if (!req) RETURN_ERROR(ERR_NO_PORT_STATE);
    if (RL_DO_DEVICE(req, RDC_OPEN) < 0) RETURN_ERROR(ERR_DEVICE_FAIL);
    return RXR_VALUE; // the port, unchanged
}

COMMAND cmd_webview_doorbell_close(RXIFRM *frm, void *ctx) {
    REBREQ *req;
    CHECK_DEVICE();
    req = WEBVIEW_DEV_REQ(1);
    if (!req) RETURN_ERROR(ERR_NO_PORT_STATE);
    if (RL_DO_DEVICE(req, RDC_CLOSE) < 0) RETURN_ERROR(ERR_DEVICE_FAIL);
    return RXR_VALUE;
}

// Reports how many events are waiting behind the doorbell.
COMMAND cmd_webview_doorbell_read(RXIFRM *frm, void *ctx) {
    REBREQ *req;
    CHECK_DEVICE();
    req = WEBVIEW_DEV_REQ(1);
    if (!req) RETURN_ERROR(ERR_NO_PORT_STATE);
    if (RL_DO_DEVICE(req, RDC_READ) < 0) RETURN_ERROR(ERR_DEVICE_FAIL);
    RXA_INT64(frm, 1) = (i64)req->actual;
    RXA_TYPE(frm, 1)  = RXT_INTEGER;
    return RXR_VALUE;
}

/***********************************************************************
**  poll-events
**
**  Pumps the native event loop and drains the extension's own queue into
**  a block of event! values - the same shape as `poll-events` of the GUI
**  extension. Each event names the webview handle it is about through the
**  EVM_HANDLE model, so a handle crosses the boundary and the GC keeps it
**  alive for as long as the event is held.
**
**  It never sleeps: sleeping is WAIT's job, and the device pumps from
**  inside it. The pump here only makes a loop of a script's own work
**  without WAIT's help.
***********************************************************************/
COMMAND cmd_webview_poll_events(RXIFRM *frm, void *ctx) {
    REBSER *blk;
    REBCNT  count, n, at = 0;
    RXIARG  val;
    REBEVT  ev;

    WebView_Destroy_Dead();
    WebView_Pump_Poll();

    n = WebView_Queue_Dropped();
    if (n) fprintf(stderr, "WebView: dropped %u events (queue full)\n", (unsigned)n);

    count = WebView_Queue_Count();
    blk = (REBSER*)RL_MAKE_BLOCK(count);
    if (!blk) RETURN_ERROR(ERR_NO_BLOCK);

    // RL_Set_Value may expand the block, and an expansion can collect - so
    // the series is protected until it is safely stored in the frame.
    RL_PROTECT_GC(blk, 1);

    for (n = 0; n < count; n++) {
        REBHOB *source;
        REBCNT  type;
        WVCALL *call;

        WebView_Queue_Get(n, &source, &type, &call);
        if (call) {
            // The call itself goes to the handle's `calls`; the event only
            // tells the script to look there. No evaluation happens in this
            // command, so the new strings cannot be collected meanwhile.
            if (source->series) {
                Append_Text(source->series, call->name);
                Append_Text(source->series, call->id);
                Append_Text(source->series, call->req);
            }
            WebView_Free_Call(call);
        }

        CLEARS(&ev);
        ev.type  = (u8)type;
        ev.model = EVM_HANDLE;      // what the GC follows
        ev.hob   = source;
        ev.flags = 0;               // no position or code

        // An event fits whole into the value slot, so it crosses by value.
        CLEARS(&val);
        COPY_MEM(&val, &ev, sizeof(ev));
        RL_SET_VALUE(blk, at++, val, RXT_EVENT);
    }

    RL_PROTECT_GC(blk, 0);
    WebView_Queue_Drain(count);

    RXA_SERIES(frm, 1) = blk;
    RXA_INDEX(frm, 1)  = 0;
    RXA_TYPE(frm, 1)   = RXT_BLOCK;
    return RXR_VALUE;
}
