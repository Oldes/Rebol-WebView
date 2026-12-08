// SPDX-License-Identifier: MIT
// =============================================================================
// Rebol/WebView extension - macOS (Cocoa/WKWebView) pump backend
// =============================================================================
//
// Manual reference counting (no -fobjc-arc), like the GUI extension.

#ifdef __APPLE__

#import <Cocoa/Cocoa.h>
#import <objc/runtime.h>

#include "gen-webview.h"
#include "webview-ext.h"
#include "webview-pump.h"

// webview's app delegate asks AppKit to terminate once the last window
// closes. That would kill the Rebol process, so turn it off.
static BOOL no_terminate_after_last(id self, SEL _cmd, id app) {
    (void)self; (void)_cmd; (void)app;
    return NO;
}

static void Keep_Process_Alive(void) {
    static BOOL patched = NO;
    id delegate;
    Method m;
    if (patched) return;
    delegate = [NSApp delegate];
    if (!delegate) return;
    m = class_getInstanceMethod([delegate class],
            @selector(applicationShouldTerminateAfterLastWindowClosed:));
    if (m) method_setImplementation(m, (IMP)no_terminate_after_last);
    patched = YES;
}

int WebView_Pump_Poll(void) {
    int n = 0, spins = 0;
    @autoreleasepool {
        NSEvent *evt;
        if (![NSThread isMainThread]) return 0;
        while ((evt = [NSApp nextEventMatchingMask:NSEventMaskAny
                                         untilDate:[NSDate distantPast]
                                            inMode:NSDefaultRunLoopMode
                                           dequeue:YES])) {
            [NSApp sendEvent:evt];
            n++;
        }
        [NSApp updateWindows];
        // WKWebView's IPC and the GCD main queue are serviced by the run loop,
        // not by the NSEvent queue, so give it a (bounded) turn as well.
        while (spins++ < 100 &&
               CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0, true) == kCFRunLoopRunHandledSource)
            n++;
    }
    return n;
}

int WebView_Pump_Create(reb_webview_context *wc) {
    @autoreleasepool {
        NSWindow *win;
        if (![NSThread isMainThread]) return 0;   // Cocoa needs the main thread

        wc->closed    = 0;
        wc->close_obs = NULL;

        [NSApplication sharedApplication];
        [NSApp setActivationPolicy:NSApplicationActivationPolicyRegular];

        wc->w = webview_create(wc->debug, NULL);
        if (!wc->w) return 0;

        win = (NSWindow*)webview_get_window(wc->w);
        if (!win) {
            // This webview version creates its window only in webview_run().
            webview_destroy(wc->w);
            wc->w = NULL;
            return 0;
        }

        Keep_Process_Alive();

        wc->close_obs = [[[NSNotificationCenter defaultCenter]
            addObserverForName:NSWindowWillCloseNotification
                        object:win
                         queue:nil
                    usingBlock:^(NSNotification *note) {
                        (void)note;
                        WebView_User_Closed(wc);
                    }] retain];

        [NSApp activateIgnoringOtherApps:YES];
        [win makeKeyAndOrderFront:nil];   // keyboard input goes to the new window
        WebView_Mark_Opened(wc);
        WebView_Pump_Poll();
        return 1;
    }
}

void WebView_Pump_Destroy(reb_webview_context *wc) {
    @autoreleasepool {
        if (wc->close_obs) {
            [[NSNotificationCenter defaultCenter] removeObserver:(id)wc->close_obs];
            [(id)wc->close_obs release];
            wc->close_obs = NULL;
        }
        if (wc->w) {
            WebView_Mark_Closed(wc);
            // Run what is still queued for this window first - e.g. the JS which
            // resolves a `reply` (webview_return only dispatches it). webview_destroy
            // would run it after releasing the browser, which crashes. Marked closed
            // before, so calls from the page arriving meanwhile are not accepted.
            WebView_Pump_Poll();
            webview_destroy(wc->w);
            wc->w = NULL;
            WebView_Pump_Poll();
        }
    }
}

void WebView_Pump_Focus(reb_webview_context *wc) {
    @autoreleasepool {
        NSWindow *win  = (NSWindow*)webview_get_window(wc->w);
        NSView   *view = (NSView*)webview_get_native_handle(wc->w,
                             WEBVIEW_NATIVE_HANDLE_KIND_BROWSER_CONTROLLER); // the WKWebView
        if (!win) return;
        [NSApp activateIgnoringOtherApps:YES];
        [win makeKeyAndOrderFront:nil];
        if (view) [win makeFirstResponder:view];
    }
}

#endif // __APPLE__
