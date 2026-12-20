#!/usr/bin/env python3
"""Inject the Netline WebView2 engine into the CI-generated windows/ runner.

Run from the repo root after the windows/ scaffolding exists (generated in
CI or committed). Fails loudly if the Flutter template anchors are missing,
so a template change breaks CI honestly instead of shipping a shell that
pretends to browse.

What it does:
  1. Appends packaging/windows/netline_engine_win.cpp to
     windows/runner/flutter_window.cpp and inserts the forward declaration
     + registration call after RegisterPlugins(...).
  2. Appends WebView2 include/link settings to windows/runner/CMakeLists.txt
     (SDK staged by the workflow at build/webview2_sdk/).
  3. Installs Netline's falcon icon (packaging/windows/app_icon.ico.b64,
     base64 because the source upload route is text-only) over the Flutter
     template's default windows/runner/resources/app_icon.ico, so neither
     the exe nor the Inno Setup installer ships a placeholder icon.
"""
import base64
import pathlib
import sys

root = pathlib.Path.cwd()
fw = root / "windows/runner/flutter_window.cpp"
cmake = root / "windows/runner/CMakeLists.txt"
engine = root / "packaging/windows/netline_engine_win.cpp"
for p in (fw, cmake, engine):
    if not p.exists():
        sys.exit(f"inject.py: missing {p}")

src = fw.read_text()
if "NetlineEngineRegister" in src:
    print("inject.py: already injected, skipping")
else:
    anchor_inc = '#include "flutter/generated_plugin_registrant.h"'
    anchor_call = "RegisterPlugins(flutter_controller_->engine());"
    for anchor in (anchor_inc, anchor_call):
        if anchor not in src:
            sys.exit(f"inject.py: anchor not found in flutter_window.cpp: {anchor}")
    src = src.replace(
        anchor_inc,
        anchor_inc
        + "\n\n// Netline WebView2 engine (packaging/windows/netline_engine_win.cpp).\n"
        + "void NetlineEngineRegister(flutter::BinaryMessenger* messenger, HWND parent);",
        1,
    )
    src = src.replace(
        anchor_call,
        anchor_call
        + "\n  NetlineEngineRegister(flutter_controller_->engine()->messenger(),\n"
        + "                        flutter_controller_->view()->GetNativeWindow());",
        1,
    )
    src += "\n\n" + engine.read_text()
    fw.write_text(src)
    print("inject.py: flutter_window.cpp patched")

cm = cmake.read_text()
if "webview2_sdk" not in cm:
    cm += """
# Netline WebView2 engine (packaging/windows/inject.py). The workflow stages
# the pinned Microsoft.Web.WebView2 NuGet SDK at build/webview2_sdk/.
target_include_directories(${BINARY_NAME} PRIVATE "${CMAKE_SOURCE_DIR}/../build/webview2_sdk/include")
target_link_libraries(${BINARY_NAME} PRIVATE "${CMAKE_SOURCE_DIR}/../build/webview2_sdk/lib/WebView2LoaderStatic.lib" ole32 shell32 shlwapi version)
"""
    cmake.write_text(cm)
    print("inject.py: runner/CMakeLists.txt patched")

icon_b64 = root / "packaging/windows/app_icon.ico.b64"
if not icon_b64.exists():
    sys.exit(f"inject.py: missing {icon_b64}")
icon = base64.b64decode(icon_b64.read_text())
if not icon.startswith(b"\x00\x00\x01\x00"):
    sys.exit("inject.py: decoded app_icon.ico is not an ICO file")
icon_dst = root / "windows/runner/resources/app_icon.ico"
icon_dst.parent.mkdir(parents=True, exist_ok=True)
icon_dst.write_bytes(icon)
print(f"inject.py: falcon app_icon.ico installed ({len(icon)} bytes)")
