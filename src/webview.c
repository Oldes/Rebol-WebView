//   ____  __   __        ______        __
//  / __ \/ /__/ /__ ___ /_  __/__ ____/ /
// / /_/ / / _  / -_|_-<_ / / / -_) __/ _ \
// \____/_/\_,_/\__/___(@)_/  \__/\__/_// /
//  ~~~ oldes.huhuman at gmail.com ~~~ /_/
//
// SPDX-License-Identifier: MIT
// =============================================================================
// Rebol/WebView extension - entry points
// =============================================================================
//
//   REB_EXT defined ... standalone webview-<os>-<arch>.rebx
//   REB_EXT absent .... compiled into the host
//
// One-time setup lives in Webview_Init(), called from the generated `_init`
// command when the module body evaluates.
//
// The entry points themselves (RX_Init, RX_Quit, RX_Abi, RX_Call of the
// library build, OS_Init_Ext_Webview of the embedded one) are generated into
// gen-webview.c.
//

#include "gen-webview.h"
#include "webview-ext.h"
#include "webview-pump.h"   // WebView_Register_Device

#include <stdio.h>

// Symbol of the registered webview handle type. Declared in the generated
// header (from the spec's `c-header:`), defined here.
REBCNT Handle_WebView = 0;

#ifndef NOT_FOUND
#define NOT_FOUND ((REBCNT)-1)
#endif

// Returns plain TRUE/FALSE, NOT an RXR_* code: RXR_FALSE is 3, which is
// truthy in C. The generated handler raises an error on FALSE, so the import fails.
int Webview_Init(void) {
	REBHSP spec;
	CLEARS(&spec);
	spec.size     = sizeof(reb_webview_context*); // see HOB_WebView
	spec.flags    = HANDLE_REQUIRES_HOB_ON_FREE;
	spec.free     = WebViewHandle_free;
	spec.get_path = WebViewHandle_get_path;
	spec.set_path = WebViewHandle_set_path;
	spec.mold     = WebViewHandle_mold;
	Handle_WebView = RL_REGISTER_HANDLE_SPEC(cb_cast("webview-handle"), &spec, sizeof(spec));
	// A failure is NOT_FOUND, not 0. Keep 0 as "not registered".
	if (Handle_WebView == NOT_FOUND) {
		Handle_WebView = 0;
		return FALSE;
	}

	// Not fatal: the windows still work through `poll-events`, only WAIT
	// will not pump them (and `event-port` stays none).
	if (!WebView_Register_Device())
		fprintf(stderr, "WebView: failed to register the device - WAIT will not pump the windows!\n");
	return TRUE;
}