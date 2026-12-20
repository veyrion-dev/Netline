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
    String? sessionState,
    bool desktopMode = false,
  }) => _call('createTab', {
    'id': id,
    'private': private,
    'container': container,
    'sessionState': sessionState,
    'desktopMode': desktopMode,
  });

  Future<void> closeTab(String id) => _call('closeTab', {'id': id});

  Future<void> setActiveTab(String id) => _call('setActiveTab', {'id': id});

  Future<void> loadUrl(String id, String url) =>
      _call('loadUrl', {'id': id, 'url': url});

  Future<void> goBack(String id) => _call('goBack', {'id': id});
  Future<void> goForward(String id) => _call('goForward', {'id': id});
  Future<void> reload(String id) => _call('reload', {'id': id});
  Future<void> stop(String id) => _call('stop', {'id': id});

  Future<void> setActiveTabs(List<String> ids) =>
      _call('setActiveTabs', {'ids': ids});

  /// Closes the engine session but keeps enough state to wake the tab.
  Future<Map<String, dynamic>> sleepTab(String id) async =>
      _asMap(await _call('sleepTab', {'id': id}));

  Future<void> flushSessionStates() => _call('flushSessionStates');

  Future<void> setDesktopMode(String id, bool enabled, {bool reload = true}) =>
      _call('setDesktopMode', {'id': id, 'enabled': enabled, 'reload': reload});

  Future<double> setTextScale(double factor, {bool reload = false}) async =>
      ((await _call<num>('setTextScale', {
                'factor': factor,
                'reload': reload,
              })) ??
              factor)
          .toDouble();

  Future<bool> requestPip(String id) async =>
      await _call<bool>('requestPip', {'id': id}) ?? false;
  Future<void> exitPip() => _call('exitPip');
  Future<bool> playlistPip() async => await _call<bool>('playlistPip') ?? false;

  Future<String?> scanQr() => _call<String>('scanQr');
  Future<String?> voiceSearch({String? languageTag, String? prompt}) =>
      _call<String>('voiceSearch', {
        'languageTag': languageTag,
        'prompt': prompt,
      });

  Future<Map<String, dynamic>> savePagePdf(
    String id, {
    required String destination, // offline | downloads | cache
    String? filename,
  }) async => _asMap(
    await _call('savePagePdf', {
      'id': id,
      'destination': destination,
      'filename': filename,
    }),
  );

  Future<bool> printPage(String id, {String? title}) async =>
      await _call<bool>('printPage', {'id': id, 'title': title}) ?? false;

  Future<Map<String, dynamic>> pdfInfo(String path) async =>
      _asMap(await _call('pdfInfo', {'path': path}));

  Future<Uint8List?> renderPdfPage(
    String path, {
    int index = 0,
    int width = 1200,
  }) => _call<Uint8List>('renderPdfPage', {
    'path': path,
    'index': index,
    'width': width,
  });

  Future<bool> printPdf(String path, {String? title}) async =>
      await _call<bool>('printPdf', {'path': path, 'title': title}) ?? false;

  Future<Map<String, dynamic>> fullPageScreenshot(
    String id, {
    String? filename,
  }) async => _asMap(
    await _call('fullPageScreenshot', {'id': id, 'filename': filename}),
  );

  Future<Map<String, dynamic>> addHomeShortcut({
    required String url,
    required String title,
    String? letter,
    int? color,
    bool dynamic = false,
  }) async => _asMap(
    await _call('addHomeShortcut', {
      'url': url,
      'title': title,
      'letter': letter,
      'color': color,
      'dynamic': dynamic,
    }),
  );

  Future<Map<String, dynamic>> sitePermissions() async =>
      _asMap(await _call('sitePermissions'));

  Future<void> setSitePermission(
    String host,
    String permission,
    String? decision, // allow | deny | null=ask
  ) => _call('setSitePermission', {
    'host': host,
    'permission': permission,
    'decision': decision,
  });

  Future<void> clearSitePermissions() => _call('clearSitePermissions');

  Future<void> setAutoplayDefault(bool allowed) =>
      _call('setAutoplayDefault', {'allowed': allowed});

  Future<Map<String, dynamic>> translationInfo(String id) async =>
      _asMap(await _call('translationInfo', {'id': id}));

  Future<int> translationDownloadSize(String from, String to) async =>
      ((await _call<num>('translationDownloadSize', {
                'from': from,
                'to': to,
              })) ??
              0)
          .toInt();

  Future<bool> translatePage(
    String id, {
    required String from,
    required String to,
    bool downloadModel = true,
  }) async =>
      await _call<bool>('translatePage', {
        'id': id,
        'from': from,
        'to': to,
        'downloadModel': downloadModel,
      }) ??
      false;

  Future<bool> restoreTranslation(String id) async =>
      await _call<bool>('restoreTranslation', {'id': id}) ?? false;

  Future<Map<String, dynamic>> autofillStatus() async =>
      _asMap(await _call('autofillStatus'));

  Future<bool> openAutofillSettings() async =>
      await _call<bool>('openAutofillSettings') ?? false;

  Future<void> resumeMedia() => _call('resumeMedia');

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
