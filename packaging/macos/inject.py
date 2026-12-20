#!/usr/bin/env python3
"""Inject the Netline WKWebView engine into the CI-generated macos/ runner.

Run from the repo root after the macos/ scaffolding exists (generated in CI
or committed). Fails loudly if the Flutter template anchors are missing, so
a template change breaks CI honestly instead of shipping a shell that
pretends to browse.

What it does:
  1. Adds `import WebKit` to macos/Runner/MainFlutterWindow.swift.
  2. Inserts the NetlineEngine attach call after RegisterGeneratedPlugins.
  3. Appends packaging/macos/NetlineEngine.swift to the same file (avoids
     editing the Xcode project file to register a new source).
  4. Installs Netline's falcon icon over the Flutter template's default
     AppIcon.appiconset: packaging/macos/app_icon_1024.png.b64 (base64
     because the source upload route is text-only) is decoded and resized
     with macOS's own `sips` to every size the template references.
"""
import base64
import pathlib
import subprocess
import sys
import tempfile

root = pathlib.Path.cwd()
main = root / "macos/Runner/MainFlutterWindow.swift"
engine = root / "packaging/macos/NetlineEngine.swift"
for p in (main, engine):
    if not p.exists():
        sys.exit(f"inject.py: missing {p}")

src = main.read_text()
if "NetlineEngine" in src:
    print("inject.py: engine already injected, skipping that part")
else:
    anchor_imp = "import FlutterMacOS"
    anchor_call = "RegisterGeneratedPlugins(registry: flutterViewController)"
    for anchor in (anchor_imp, anchor_call):
        if anchor not in src:
            sys.exit(f"inject.py: anchor not found in MainFlutterWindow.swift: {anchor}")

    src = src.replace(anchor_imp, anchor_imp + "\nimport WebKit", 1)
    src = src.replace(
        anchor_call,
        anchor_call
        + "\n    NetlineEngine.shared.attach(window: self, controller: flutterViewController)",
        1,
    )
    src += "\n\n" + engine.read_text()
    main.write_text(src)
    print("inject.py: MainFlutterWindow.swift patched")

icon_b64 = root / "packaging/macos/app_icon_1024.png.b64"
if not icon_b64.exists():
    sys.exit(f"inject.py: missing {icon_b64}")
icon = base64.b64decode(icon_b64.read_text())
if not icon.startswith(b"\x89PNG\r\n\x1a\n"):
    sys.exit("inject.py: decoded app icon is not a PNG file")
iconset = root / "macos/Runner/Assets.xcassets/AppIcon.appiconset"
iconset.mkdir(parents=True, exist_ok=True)
with tempfile.TemporaryDirectory() as tmp:
    master = pathlib.Path(tmp) / "app_icon_1024.png"
    master.write_bytes(icon)
    for size in (16, 32, 64, 128, 256, 512, 1024):
        dst = iconset / f"app_icon_{size}.png"
        if size == 1024:
            dst.write_bytes(icon)
        else:
            subprocess.run(
                ["sips", "-z", str(size), str(size), str(master), "--out", str(dst)],
                check=True,
                capture_output=True,
                text=True,
            )
        if not dst.exists() or dst.stat().st_size == 0:
            sys.exit(f"inject.py: failed to produce {dst}")
print("inject.py: falcon AppIcon.appiconset installed (16-1024px)")
