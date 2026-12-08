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

#include "gen-webview.h"
#include "webview-ext.h"
#include "webview-pump.h"   // WebView_Register_Device

#include <stdio.h>

#ifdef REB_EXT
// Standalone builds are their own binary and must supply the storage.
// Embedded builds use host-lib.c's definition, declared extern by reb-lib.h.
RL_LIB *RL;
#endif

// Symbol of the registered webview handle type. Declared in the generated
// header (from the spec's `c-header:`), defined here.
REBCNT Handle_WebView = 0;

#ifndef NOT_FOUND
#define NOT_FOUND ((REBCNT)-1)
#endif

// Returns plain TRUE/FALSE, NOT an RXR_* code.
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


#ifdef REB_EXT

/***********************************************************************
**  Standalone extension library
***********************************************************************/

RXIEXT const char *RX_Init(int opts, RL_LIB *lib) {
	REBYTE ver[8];
	// The host's function table must be at least as long as ours, or a
	// newer RL_ function would be called past its end. Checked before
	// anything else - even RL_VERSION goes through the table.
	if (!RL_LIB_OK(opts)) return 0;
	RL = lib;
	RL_VERSION(ver);
	debug_print(
		"RXinit webview-extension; Rebol v%i.%i.%i\n",
		ver[1], ver[2], ver[3]);

	if (MIN_REBOL_VERSION > VERSION(ver[1], ver[2], ver[3])) {
		debug_print(
			"Needs at least Rebol v%i.%i.%i!\n",
			 MIN_REBOL_VER, MIN_REBOL_REV, MIN_REBOL_UPD);
		return 0;
	}
	if (!CHECK_STRUCT_ALIGN) {
		trace("CHECK_STRUCT_ALIGN failed!");
		return 0;
	}
	return WEBVIEW_EXT_INIT_CODE;
}

RXIEXT int RX_Quit(int opts) {
	return 0;
}

// Reports the RL_API ABI this was built against.
RXIEXT int RX_Abi(void) {
	return RL_ABI_VERSION;
}

// Resolved by name; the bounds-checked dispatcher is in gen-webview.c.
RXIEXT int RX_Call(int cmd, RXIFRM *frm, void *ctx) {
	return Webview_RX_Call(cmd, frm, ctx);
}

#endif