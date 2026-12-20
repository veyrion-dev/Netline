Netline for Windows
===================

Engine disclosure (read this): on Windows, Netline's web engine is
WebView2 — which IS Chromium, the Microsoft Edge engine. Netline's rule
is "no Chromium", and Android (GeckoView), Linux (WebKitGTK) and macOS
(WKWebView) all honour it. Windows is the one exception, made openly:
there is no maintained embeddable non-Chromium engine for Windows
(Mozilla's GeckoView is Android-only, desktop Gecko embedding/XULRunner
was discontinued, and the WebKit Windows port has no embeddable SDK), so
the choice was WebView2 or no Windows version at all.

Requirements: the Microsoft Edge WebView2 Runtime (Evergreen). It is
preinstalled on Windows 11 and most Windows 10 systems. If Netline shows
a "WebView2 Runtime not found" error, install the Evergreen bootstrapper
from Microsoft's WebView2 download page, then restart Netline.

This installer is unsigned, so Windows SmartScreen may warn on first run
("Windows protected your PC" -> More info -> Run anyway). Only install
builds downloaded from the official Netline GitHub release page.

Full research and sources: docs/desktop-windows-macos.md in the repo.
