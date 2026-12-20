// Dart side of the native GTK3/WebKitGTK embedding
// (linux/runner/netline_engine.cc). One WebKitWebView per tab; Dart owns
// layout and reports the web-content rectangle for geometry sync.
import 'package:flutter/services.dart';

class EngineEvent {
  EngineEvent(this.type, this.id, this.data);
  final String type;
  final int id;
  final Map<String, dynamic> data;
  String get url => data['url']?.toString() ?? '';
  String get title => data['title']?.toString() ?? '';
}

class DesktopEngine {
  DesktopEngine() {
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'event' && call.arguments is Map) {
        final map = Map<String, dynamic>.from(call.arguments as Map);
        onEvent?.call(EngineEvent(
          map['type']?.toString() ?? '',
          (map['id'] as num?)?.toInt() ?? -1,
          map,
        ));
      }
      return null;
    });
  }

  static const _channel = MethodChannel('netline/desktop_engine');
  void Function(EngineEvent event)? onEvent;

  Future<void> _call(String method, [Map<String, dynamic>? args]) async {
    try {
      await _channel.invokeMethod(method, args);
    } on MissingPluginException {
      // Non-Linux / test environment: UI still renders, pages don't load.
    } on PlatformException {
      // Native side rejected; callers surface state, never crash the UI.
    }
  }

  Future<void> createTab(int id, {String? url}) =>
      _call('createTab', {'id': id, 'url': ?url});
  Future<void> closeTab(int id) => _call('closeTab', {'id': id});
  Future<void> setActiveTab(int id) => _call('setActiveTab', {'id': id});
  Future<void> loadUrl(int id, String url) =>
      _call('loadUrl', {'id': id, 'url': url});
  Future<void> goBack(int id) => _call('goBack', {'id': id});
  Future<void> goForward(int id) => _call('goForward', {'id': id});
  Future<void> reload(int id, {bool bypassCache = false}) =>
      _call('reload', {'id': id, 'bypassCache': bypassCache});
  Future<void> stop(int id) => _call('stop', {'id': id});

  /// Geometry sync: rectangle (logical px) the active web view must occupy.
  Future<void> setBounds(double x, double y, double w, double h,
          {required bool visible}) =>
      _call('setBounds',
          {'x': x, 'y': y, 'width': w, 'height': h, 'visible': visible});

  Future<void> setZoom(int id, double zoom) =>
      _call('setZoom', {'id': id, 'zoom': zoom});
  Future<void> find(int id, String query, {bool forward = true}) =>
      _call('find', {'id': id, 'query': query, 'forward': forward});
  Future<void> findStop(int id) => _call('findStop', {'id': id});

  Future<void> setShield(bool enabled, List<String> domains) =>
      _call('setShield', {'enabled': enabled, 'domains': domains});

  /// [uri] e.g. socks5://127.0.0.1:10808; empty clears to no-proxy.
  Future<void> setProxy(String uri) => _call('setProxy', {'uri': uri});
  Future<void> setKillSwitch(bool enabled) =>
      _call('setKillSwitch', {'enabled': enabled});

  Future<String?> evaluateJs(int id, String script) async {
    try {
      return await _channel
          .invokeMethod<String>('evaluateJs', {'id': id, 'script': script});
    } catch (_) {
      return null;
    }
  }

  Future<void> toggleFullscreen() => _call('toggleFullscreen');
  Future<void> printPage(int id) => _call('printPage', {'id': id});
  Future<void> showInspector(int id) => _call('showInspector', {'id': id});
  Future<void> clearBrowsingData() => _call('clearBrowsingData');
  Future<void> allowTlsForHost(int id) =>
      _call('allowTlsForHost', {'id': id});

  Future<Map<String, String>> versions() async {
    try {
      final v = await _channel.invokeMethod<Map>('getVersions');
      return {
        'webkit': v?['webkit']?.toString() ?? '?',
        'gtk': v?['gtk']?.toString() ?? '?',
      };
    } catch (_) {
      return {'webkit': '?', 'gtk': '?'};
    }
  }
}
