import 'package:flutter/services.dart';

/// Dart wrapper over the GeckoView engine channels (contract: SPEC.md).
/// MethodChannel `netline/engine`, EventChannel `netline/events`.
class Engine {
  static const MethodChannel _methods = MethodChannel('netline/engine');
  static const EventChannel _eventChannel = EventChannel('netline/events');

  Stream<Map<String, dynamic>>? _events;

  /// Engine events: maps with `type` and `tabId` plus event-specific fields.
  Stream<Map<String, dynamic>> get events {
    _events ??= _eventChannel.receiveBroadcastStream().map((e) {
      if (e is Map) {
        return e.map((k, v) => MapEntry(k.toString(), v));
      }
      return <String, dynamic>{'type': 'unknown', 'value': e};
    });
    return _events!;
  }

  Future<T?> _call<T>(String method, [Map<String, dynamic>? args]) =>
      _methods.invokeMethod<T>(method, args);

  Map<String, dynamic> _asMap(Object? v) {
    if (v is Map) return v.map((k, val) => MapEntry(k.toString(), val));
    return <String, dynamic>{};
  }

  /// Returns {geckoviewVersion: String}.
  Future<Map<String, dynamic>> init() async => _asMap(await _call('init'));

  Future<void> createTab(
    String id, {
    bool private = false,
    String? container,
  }) => _call('createTab', {
    'id': id,
    'private': private,
    'container': container,
  });

  Future<void> closeTab(String id) => _call('closeTab', {'id': id});

  Future<void> setActiveTab(String id) => _call('setActiveTab', {'id': id});

  Future<void> loadUrl(String id, String url) =>
      _call('loadUrl', {'id': id, 'url': url});

  Future<void> goBack(String id) => _call('goBack', {'id': id});
  Future<void> goForward(String id) => _call('goForward', {'id': id});
  Future<void> reload(String id) => _call('reload', {'id': id});
  Future<void> stop(String id) => _call('stop', {'id': id});

  /// Runs JS in the active tab via the shield extension; result is a JSON string.
  Future<String?> evalActive(String code) =>
      _call<String>('evalActive', {'code': code});

  /// Passes a command to the shield extension (setSiteRule, setAggressive,
  /// setListsEnabled, getStats, zapElement, setDarkMode, setUserscripts,
  /// setCustomCss, fillForm, setPrivacyPrefs, ...).
  Future<dynamic> shieldCommand(
    String command, [
    Map<String, dynamic> args = const {},
  ]) => _call('shieldCommand', {'command': command, 'args': args});

  Future<void> clearSiteData(String host) =>
      _call('clearSiteData', {'host': host});
  Future<void> clearAllData() => _call('clearAllData');

  Future<Map<String, dynamic>> installAddon(String url) async =>
      _asMap(await _call('installAddon', {'url': url}));

  Future<Map<String, dynamic>> installAddonFile(String path) async =>
      _asMap(await _call('installAddonFile', {'path': path}));

  Future<List<Map<String, dynamic>>> listAddons() async {
    final raw = await _call<List<dynamic>>('listAddons');
    return (raw ?? const []).map(_asMap).toList();
  }

  Future<void> setAddonEnabled(String id, bool enabled) =>
      _call('setAddonEnabled', {'id': id, 'enabled': enabled});

  Future<void> uninstallAddon(String id) => _call('uninstallAddon', {'id': id});

  Future<void> startDownload({
    required String id,
    required String url,
    String? filename,
    String? cookie,
    String? userAgent,
    String? referer,
  }) => _call('startDownload', {
    'id': id,
    'url': url,
    'filename': filename,
    'cookie': cookie,
    'userAgent': userAgent,
    'referer': referer,
  });

  Future<void> pauseDownload(String id) => _call('pauseDownload', {'id': id});
  Future<void> resumeDownload(String id) => _call('resumeDownload', {'id': id});
  Future<void> cancelDownload(String id) => _call('cancelDownload', {'id': id});

  /// SAF picker; returns a cache-copy path or null when cancelled.
  Future<String?> pickFile({String mime = '*/*'}) =>
      _call<String>('pickFile', {'mime': mime});

  Future<void> shareText(String text) => _call('shareText', {'text': text});
  Future<void> openExternal(String url) => _call('openExternal', {'url': url});

  Future<bool> requestDefaultBrowser() async =>
      await _call<bool>('requestDefaultBrowser') ?? false;
  Future<bool> isDefaultBrowser() async =>
      await _call<bool>('isDefaultBrowser') ?? false;

  /// AES-GCM with an Android Keystore key; returns base64 ciphertext.
  Future<String> keystoreEncrypt(String plain) async =>
      await _call<String>('keystoreEncrypt', {'plain': plain}) ?? '';
  Future<String> keystoreDecrypt(String cipher) async =>
      await _call<String>('keystoreDecrypt', {'cipher': cipher}) ?? '';

  Future<bool> biometricAuth(String title) async =>
      await _call<bool>('biometricAuth', {'title': title}) ?? false;

  Future<void> playMedia(String path, {String? title, bool isVideo = false}) =>
      _call('playMedia', {'path': path, 'title': title, 'isVideo': isVideo});
  Future<void> pauseMedia() => _call('pauseMedia');
  Future<void> stopMedia() => _call('stopMedia');
  Future<Map<String, dynamic>> mediaState() async =>
      _asMap(await _call('mediaState'));

  /// Copies [path] into the public Downloads folder; returns the public path.
  Future<String?> saveToDownloads(String path, String filename) =>
      _call<String>('saveToDownloads', {'path': path, 'filename': filename});
}
