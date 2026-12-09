// SPDX-License-Identifier: MIT
// =============================================================================
// Rebol/WebView extension - device and event queue (all platforms)
// =============================================================================
//
// Modelled on the GUI extension (see Poll_Gui and the event queue in gui.c and
// gui-commands.c).
//
// 1. RDO_AUTO_POLL makes the host call Poll_WebView() from OS_Wait, so the
//    native event loop (Cocoa / GLib / Win32) is pumped while the interpreter
//    sits in WAIT - one sleep serves both Rebol's own queue and the windows.
//
// 2. WebView events are NOT posted to system/ports/event. The extension keeps
//    its own queue and `poll-events` drains it into a block of event! values.
//    What IS posted is a single wake event on a port of the extension's own
//    (the `webview` scheme): a doorbell, so WAIT returns when something is
//    queued rather than at the end of its timeout.
//
// The queue is a fixed ring, written without allocating: producers run inside
// the pump, which can be inside a modal OS loop (dragging or resizing a
// window), where calling back into the interpreter would be a bad idea. The
// doorbell is therefore rung from the poll, never from a producer.
//
// The poll ALWAYS answers DR_DONE. The REBREQ it is handed is a temporary on
// the host's C stack; DR_PEND would link it into the pending list and corrupt
// every later walk of that list (see the note on Poll_Gui).

#include "gen-webview.h"
#include "webview-ext.h"
#include "webview-pump.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

int Webview_Dev_Id = 0;                 // 0 = not registered

// Windows that are open: created, not closed by the user, not destroyed.
// Kept as a counter because the poll runs on every WAIT the program makes,
// so the answer has to be a load rather than a walk.
static int Open_Windows = 0;


//== event queue ==============================================================
// The size must stay a power of two - the free running counters are masked,
// not wrapped, so that `Head - Tail` is the count even across overflow.

#define WV_QUEUE_SIZE 64
#define WV_QUEUE_MASK (WV_QUEUE_SIZE - 1)

typedef struct {
    REBHOB *source;     // the webview handle the event is about
    REBCNT  type;       // an EVT_* code (the core's own vocabulary)
    WVCALL *call;       // EVT_CUSTOM: the JS call; else NULL
} WVEVT;

static WVEVT   Queue[WV_QUEUE_SIZE];
static REBCNT  Head    = 0;             // next slot to be written
static REBCNT  Tail    = 0;             // next slot to be read
static REBCNT  Dropped = 0;             // reported by the next poll-events
static REBOOL  Rung    = FALSE;         // doorbell rung, queue not yet drained

#define QUEUE_COUNT() ((REBCNT)(Head - Tail))

void WebView_Queue_Event(REBHOB *source, REBCNT type) {
    WVEVT *evt;
    if (!source) return;
    if (QUEUE_COUNT() >= WV_QUEUE_SIZE) { Dropped++; return; }
    evt = &Queue[Head & WV_QUEUE_MASK];
    evt->source = source;
    evt->type   = type;
    evt->call   = NULL;
    Head++;
}

void WebView_Free_Call(WVCALL *call) {
    if (!call) return;
    free(call->name);
    free(call->id);
    free(call->req);
    free(call);
}

static char *Copy_Text(const char *s) {
    size_t len = strlen(s) + 1;
    char *copy = (char*)malloc(len);
    if (copy) memcpy(copy, s, len);
    return copy;
}

// Queues a call of a bound JS function as a `custom` event. Runs inside the
// pump, so the strings are copied with malloc - no Rebol series are made
// here; `poll-events` converts them. Returns FALSE when it was not queued,
// so the caller can reject the JS promise instead of leaving it pending.
int WebView_Queue_Call(REBHOB *source, const char *name, const char *id, const char *req) {
    WVCALL *call;
    WVEVT  *evt;

    if (!source) return FALSE;
    if (QUEUE_COUNT() >= WV_QUEUE_SIZE) { Dropped++; return FALSE; }

    call = (WVCALL*)calloc(1, sizeof(WVCALL));
    if (!call) return FALSE;
    call->name = Copy_Text(name);
    call->id   = Copy_Text(id);
    call->req  = Copy_Text(req ? req : "[]");
    if (!call->name || !call->id || !call->req) {
        WebView_Free_Call(call);
        return FALSE;
    }
    evt = &Queue[Head & WV_QUEUE_MASK];
    evt->source = source;
    evt->type   = EVT_CUSTOM;
    evt->call   = call;
    Head++;
    return TRUE;
}

REBCNT WebView_Queue_Count(void) {
    return QUEUE_COUNT();
}

// Event `n` of the queue (0 = oldest) without removing it.
void WebView_Queue_Get(REBCNT n, REBHOB **source, REBCNT *type, WVCALL **call) {
    WVEVT *evt = &Queue[(Tail + n) & WV_QUEUE_MASK];
    *source = evt->source;
    *type   = evt->type;
    *call   = evt->call;
}

// Removes the `count` oldest events; the queue may ring the doorbell again.
// Their calls now belong to the caller (`poll-events` frees them).
void WebView_Queue_Drain(REBCNT count) {
    Tail += count;
    Rung = FALSE;
}

// Reports (once) how many events were lost because the queue was full.
REBCNT WebView_Queue_Dropped(void) {
    REBCNT n = Dropped;
    Dropped = 0;
    return n;
}

// A handle going away takes its queued events with it: they would otherwise
// name a handle which has been collected.
void WebView_Purge_Events(REBHOB *source) {
    WVEVT  kept[WV_QUEUE_SIZE];
    REBCNT n, count = QUEUE_COUNT(), keep = 0;

    for (n = 0; n < count; n++) {
        WVEVT *evt = &Queue[(Tail + n) & WV_QUEUE_MASK];
        if (evt->source != source) kept[keep++] = *evt;
        else WebView_Free_Call(evt->call);
    }
    for (n = 0; n < keep; n++) Queue[n] = kept[n];
    Tail = 0;
    Head = keep;
    // Nothing left to deliver: the next event must ring the doorbell again,
    // as no `poll-events` will come to drain (and so reset) this batch.
    if (!keep) Rung = FALSE;
}


//== open windows =============================================================

void WebView_Mark_Opened(reb_webview_context *wc) {
    wc->closed = 0;
    Open_Windows++;
}

// Idempotent: the user closing the window and a later `close`/release both
// call this, and the window must only be counted out once. Queues nothing -
// the script itself asked for this.
void WebView_Mark_Closed(reb_webview_context *wc) {
    if (wc->closed) return;
    wc->closed = 1;
    if (Open_Windows > 0) Open_Windows--;
}

// The USER closed the window (the native window is gone or going): count it
// out, and tell the script with a `close` event.
void WebView_User_Closed(reb_webview_context *wc) {
    if (wc->closed) return;
    WebView_Mark_Closed(wc);
    WebView_Queue_Event(wc->hob, EVT_CLOSE);
}


//== deferred destruction =====================================================
// A handle's free callback runs inside the GC, where no native code may run:
// destroying a window can dispatch messages, run the run loop or call bound
// JS callbacks. So the window is only queued here and destroyed later.

static reb_webview_context *Dead = NULL;

// Called from WebViewHandle_free (inside the GC). No native calls, no events.
void WebView_Bury(reb_webview_context *wc) {
    WebView_Mark_Closed(wc);   // the pump may run before it is destroyed
    wc->hob = NULL;            // nothing may name the collected handle
    wc->next_dead = Dead;
    Dead = wc;
}

void WebView_Destroy_Dead(void) {
    while (Dead) {
        reb_webview_context *wc = Dead;
        Dead = wc->next_dead;
        WebView_Pump_Destroy(wc);   // no-op when `close` destroyed it already
        // The native window is gone, so nothing can call the bindings now.
        while (wc->bindings) {
            WVBIND *b = wc->bindings;
            wc->bindings = b->next;
            free(b->name);
            free(b);
        }
        free(wc);
    }
}


//== device ===================================================================

// The one port this device serves (the `webview` scheme, opened once by the
// module's mezzanine). Nothing travels through it - it is the doorbell. A
// second `open` replaces it: there is one window system and one queue.
static REBREQ *Webview_Dev_Port = 0;

static DEVICE_CMD Init_WebView(REBREQ *dr) {
    REBDEV *dev = (REBDEV*)dr;
    SET_FLAG(dev->flags, RDF_INIT);
    return DR_DONE;
}

static DEVICE_CMD Quit_WebView(REBREQ *dr) {
    WebView_Destroy_Dead();
    Webview_Dev_Port = 0;
    return DR_DONE;
}

static DEVICE_CMD Open_WebView(REBREQ *req) {
    Webview_Dev_Port = req;
    SET_OPEN(req);
    return DR_DONE;
}

static DEVICE_CMD Close_WebView(REBREQ *req) {
    if (Webview_Dev_Port == req) Webview_Dev_Port = 0;
    SET_CLOSED(req);
    return DR_DONE;
}

// How many events `poll-events` would hand back right now.
static DEVICE_CMD Read_WebView(REBREQ *req) {
    if (!IS_OPEN(req)) { req->error = RDE_NO_INIT; return DR_ERROR; }
    req->actual = QUEUE_COUNT();
    return DR_DONE;
}

// Rings the doorbell: one Rebol event, so that WAIT returns now. The event
// carries the port SERIES (EVM_PORT), which is what the GC marks, so the
// port cannot be collected while the event is queued. RL_Event appends;
// RL_Update_Event would silently overwrite an unhandled event of another port.
// Returns TRUE when the event was posted.
static REBOOL Signal_WebView(void) {
    REBEVT evt;

    // No port means nobody asked to be woken: a loop of a script's own that
    // drives `poll-events` needs no event at all.
    if (!Webview_Dev_Port || !Webview_Dev_Port->port) return FALSE;

    CLEARS(&evt);
    evt.type  = EVT_PENDING;
    evt.model = EVM_PORT;
    evt.port  = (REBSER*)Webview_Dev_Port->port;
    return RL_EVENT(&evt) ? TRUE : FALSE;
}

// Rings once per batch: on the first poll which finds the queue non-empty,
// and not again until `poll-events` has drained it. Asked HERE, not from the
// producers - see the note at the top. Counts as rung only when the event
// was really posted, so a port opened later, or a full event queue, gets
// another try on the next poll.
static void Ring_Doorbell(void) {
    if (QUEUE_COUNT() == 0 || Rung) return;
    Rung = Signal_WebView();
}

static DEVICE_CMD Poll_WebView(REBREQ *dr) {
    WebView_Destroy_Dead();
    // Nothing to pump with no window open: an extension which was imported
    // and never used must not wake the window system on every WAIT.
    if (Open_Windows > 0) {
#ifdef WEBVIEW_TRACE_POLL
        {   // compile with -DWEBVIEW_TRACE_POLL to see whether the host polls
            static unsigned polls = 0;
            if (++polls % 50 == 1)
                fprintf(stderr, "webview poll #%u, windows=%d\n", polls, Open_Windows);
        }
#endif
        WebView_Pump_Poll();
    }
    // Also when the last window is gone: its `close` event is still waiting.
    Ring_Doorbell();
    return DR_DONE;
}

static DEVICE_CMD_FUNC WebView_Dev_Cmds[RDC_MAX] = {
    Init_WebView,
    Quit_WebView,
    Open_WebView,
    Close_WebView,
    Read_WebView,
    0,       // RDC_WRITE
    Poll_WebView,
    0,       // RDC_CONNECT
    0,       // RDC_QUERY
};

DEFINE_DEV(Dev_WebView, "Rebol WebView device", 1, WebView_Dev_Cmds, RDC_MAX, 0);

// Called once from Webview_Init(). Returns plain TRUE/FALSE.
int WebView_Register_Device(void) {
    // DEFINE_DEV leaves flags zeroed, so ask for polling before registering.
    SET_FLAG(Dev_WebView.flags, RDO_AUTO_POLL);
    // Pumped also during a long evaluation (from the evaluator, between two
    // steps), so the windows keep repainting. Poll_WebView only queues.
    SET_FLAG(Dev_WebView.flags, RDO_POLL_EVAL);
    Webview_Dev_Id = RL_REGISTER_DEVICE(&Dev_WebView, sizeof(REBDEV));
    // A failure is a negative RDR_* code, not 0. Keep 0 as "not registered",
    // so the doorbell commands can refuse instead of using a bogus id.
    if (Webview_Dev_Id > 0) return TRUE;
    Webview_Dev_Id = 0;
    return FALSE;
}
