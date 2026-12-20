// Netline Linux desktop engine: custom GTK3 + WebKitGTK 4.1 embedding.
//
// Flutter Linux has no PlatformView for arbitrary GTK widgets, so the
// runner composes the Flutter view (FlView, full window: tabs/toolbar/
// panels) with one WebKitWebView per tab inside a GtkFixed. The Dart side
// owns layout and reports the web-content rectangle through the
// "netline/desktop_engine" method channel; this file keeps the active
// WebKitWebView exactly on that rectangle (geometry sync) and hides the
// rest. No Chromium/CEF/Electron/Android WebView anywhere: the page
// engine is WebKitGTK (system webkit2gtk-4.1, libsoup3).
#ifndef RUNNER_NETLINE_ENGINE_H_
#define RUNNER_NETLINE_ENGINE_H_

#include <flutter_linux/flutter_linux.h>
#include <gtk/gtk.h>

// Creates the engine, installs |view| and the (initially empty) web views
// into |window|, and registers the method channel on |view|'s messenger.
// Call once from my_application_activate instead of adding |view| directly.
void netline_engine_attach(GtkWindow* window, FlView* view);

#endif  // RUNNER_NETLINE_ENGINE_H_
