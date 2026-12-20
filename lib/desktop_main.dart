// Netline Linux desktop entrypoint.
// Build: flutter build linux --release -t lib/desktop_main.dart
// The Android entrypoint (lib/main.dart) is untouched.
import 'package:flutter/material.dart';

import 'desktop/app.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const NetlineDesktopApp());
}
