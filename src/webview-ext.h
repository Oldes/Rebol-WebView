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
#ifdef _WIN32
#include "webview.h"
#include <windows.h>
#else
#include "webview/webview.h"
#include <pthread.h>
#include <time.h>
#include <errno.h>  // ETIMEDOUT, EINVAL, etc.
#endif
#include <stddef.h>

typedef struct reb_webview_context {
	webview_t w;
	int debug;
	int width;  // initial window width
	int height; // initial window height
	webview_hint_t hint;   // new size hints
#ifdef _WIN32
	uintptr_t thread;
	void *lock;
#else
	pthread_t thread;
	pthread_mutex_t lock_mutex;
	pthread_cond_t  lock_cond;
	int             lock_signaled;  // 0 = not ready, 1 = ready
#endif
} reb_webview_context;

// Handle callbacks (named after the handle type)
int WebViewHandle_free(void* hndl);
int WebViewHandle_get_path(REBHOB *hob, REBCNT word, REBCNT *type, RXIARG *arg);
int WebViewHandle_set_path(REBHOB *hob, REBCNT word, REBCNT *type, RXIARG *arg);
int WebViewHandle_mold(REBHOB *hob, REBSER *str);

#endif // WEBVIEW_EXT_H
