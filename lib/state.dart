import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'engine.dart';
import 'features/passwords_screen.dart';
import 'features/v11_logic.dart';
import 'i18n.dart';
import 'store.dart';
import 'theme.dart';

class TabInfo {
  TabInfo({
    required this.id,
    this.url = '',
    this.title = '',
    this.private = false,
    this.container,
    this.group,
    this.progress = 0,
    this.loading = false,
    this.sleeping = false,
    this.appMode = false,
    this.sessionState = '',
  });

  final String id;
  String url;
  String title;
  bool private;
  String? container;
  String? group;
  int progress; // 0..100
  bool loading;
  bool sleeping;
  bool appMode; // opened from a home-screen site shortcut (minimal chrome)
  String sessionState;
  String webAppManifest = '';
  String? translationFrom;
  bool mediaPlaying = false;
  String mediaTitle = '';
  int lastActiveMs = DateTime.now().millisecondsSinceEpoch;

  /// Local navigation stack (for back/forward enablement; engine is source
  /// of truth for actual history).
  final List<String> navStack = [];
  int navIndex = -1;
  List<Map<String, dynamic>> mediaItems = [];

  bool get canGoBack => navIndex > 0;
  bool get canGoForward => navIndex >= 0 && navIndex < navStack.length - 1;
  String get host => Uri.tryParse(url)?.host ?? '';
  bool get isBlank => url.isEmpty || url == 'about:blank';

  void recordNavigation(String newUrl) {
    if (newUrl.isEmpty || newUrl == 'about:blank') return;
    if (navIndex >= 0 && navStack[navIndex] == newUrl) return;
    if (navIndex < navStack.length - 1) {
      navStack.removeRange(navIndex + 1, navStack.length);
    }
    navStack.add(newUrl);
    navIndex = navStack.length - 1;
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'url': url,
    'title': title,
    'private': private,
    'container': container,
    'group': group,
    'sleeping': sleeping,
    'sessionState': sessionState,
  };

  factory TabInfo.fromJson(Map<String, dynamic> j) => TabInfo(
    id: j['id']?.toString() ?? '',
    url: j['url']?.toString() ?? '',
    title: j['title']?.toString() ?? '',
    private: j['private'] == true,
    container: j['container']?.toString(),
    group: j['group']?.toString(),
    sleeping: j['sleeping'] == true,
    sessionState: j['sessionState']?.toString() ?? '',
  );
}

class Bookmark {
  Bookmark({required this.title, required this.url});
  String title;
  String url;
  Map<String, dynamic> toJson() => {'title': title, 'url': url};
  factory Bookmark.fromJson(Map<String, dynamic> j) => Bookmark(
    title: j['title']?.toString() ?? '',
    url: j['url']?.toString() ?? '',
  );
}

class HistoryEntry {
  HistoryEntry({required this.title, required this.url, required this.ts});
  String title;
  String url;
  int ts; // epoch ms
  Map<String, dynamic> toJson() => {'title': title, 'url': url, 'ts': ts};
  factory HistoryEntry.fromJson(Map<String, dynamic> j) => HistoryEntry(
    title: j['title']?.toString() ?? '',
    url: j['url']?.toString() ?? '',
    ts: (j['ts'] as num?)?.toInt() ?? 0,
  );
}

class PinnedSite {
  PinnedSite({required this.title, required this.url});
  String title;
  String url;
  Map<String, dynamic> toJson() => {'title': title, 'url': url};
  factory PinnedSite.fromJson(Map<String, dynamic> j) => PinnedSite(
    title: j['title']?.toString() ?? '',
    url: j['url']?.toString() ?? '',
  );
}

class ContainerInfo {
  ContainerInfo({required this.name, required this.color});
  String name;
  int color; // ARGB
  Map<String, dynamic> toJson() => {'name': name, 'color': color};
  factory ContainerInfo.fromJson(Map<String, dynamic> j) => ContainerInfo(
    name: j['name']?.toString() ?? '',
    color: (j['color'] as num?)?.toInt() ?? 0xFF007AFF,
  );
}

/// Central browser state (contract: SPEC.md) + settings/site rules/downloads.
class BrowserState extends ChangeNotifier with WidgetsBindingObserver {
  BrowserState({Store? store, Engine? engine})
    : store = store ?? Store(),
      engine = engine ?? Engine();

  final Store store;
  final Engine engine;
  final GlobalKey<NavigatorState> navigatorKey = GlobalKey<NavigatorState>();

  String lang = 'en';
  String langSetting = 'auto'; // auto | ar | en
  bool get rtl => lang == 'ar';
  String t(String key) => L.t(key, lang);

  List<TabInfo> tabs = [];
  String activeTabId = '';
  TabInfo get active => tabs.firstWhere(
    (tab) => tab.id == activeTabId,
    orElse: () => tabs.isNotEmpty ? tabs.first : TabInfo(id: 'none'),
  );

  List<Bookmark> bookmarks = [];
  List<HistoryEntry> history = [];
  List<PinnedSite> pinned = [];
  List<TabInfo> recentlyClosed = [];
  List<ContainerInfo> containers = [];

  Map<String, int> blockedByHost = {};
  Map<String, Map<String, int>> blockedCategories = {};
  int blockedTotal = 0;

  /// host -> {enabled, aggressive, cookies, scripts, dark, desktop}
  Map<String, Map<String, bool>> siteRules = {};

  String searchEngine = 'brave'; // brave | duckduckgo
  String? homeWallpaperPath; // device image; null = built-in wallpaper
  String wallpaperMode = 'fixed'; // fixed | autoLaunch | daily
  int wallpaperIndex = 0; // built-in palette 0..5
  static const int wallpaperCount = 6;

  int get effectiveWallpaperIndex => wallpaperMode == 'daily'
      ? DateTime.now().difference(DateTime(DateTime.now().year)).inDays %
            wallpaperCount
      : wallpaperIndex % wallpaperCount;
  bool glassBlur = false;
  String themeSetting = 'system'; // system | light | dark
  Map<String, bool> privacy = {
    'doh': true,
    'webrtc': true,
    'resistFingerprint': false,
    'gpc': true,
    'httpsUpgrade': true,
    'stripQuery': true,
  };

  String engineVersion = '';
  bool engineReady = false;
  bool fullscreen = false;
  bool pipActive = false;

  // v1.1 settings
  bool verticalTabs = false;
  String? splitTabId;
  bool gesturesEnabled = true;
  String dataSaverMode = 'off'; // off | lite | strict
  Map<String, dynamic> dataSaverStats = {};
  double textScale = 1.0;
  bool textReflow = false;
  bool autoplayDefault = false;
  int tabSleepMinutes = 15; // 0 = never
  bool sessionRestoreEnabled = true;
  bool crashRecovered = false;
  List<OfflinePage> offlinePages = [];
  Timer? _sleepTimer;
  Map<String, String>? pendingLogin; // {host, username} for PasswordsScreen
  List<Map<String, dynamic>> downloads = [];

  final Set<String> _engineTabs = {};
  StreamSubscription<Map<String, dynamic>>? _eventSub;
  int _idCounter = 0;
  bool _initialized = false;

  String _newId() =>
      'tab-${DateTime.now().millisecondsSinceEpoch}-${_idCounter++}';

  // ------------------------------------------------------------------ init
  Future<void> init() async {
    if (_initialized) return;
    _initialized = true;
    await store.init();
    _restore();
    WidgetsBinding.instance.addObserver(this);
    _eventSub = engine.events.listen(_onEvent, onError: (_) {});
    try {
      final info = await engine.init();
      engineVersion = info['geckoviewVersion']?.toString() ?? '';
      engineReady = true;
    } on PlatformException catch (e) {
      toast('${t('engineFailed')}: ${e.message ?? e.code}');
    } on MissingPluginException {
      // Engine plugin not registered yet (e.g. desktop analyze run).
      engineReady = false;
    } catch (_) {
      engineReady = false;
    }
    await _applyPrivacyPrefs();
    await _applyV11Settings();
    _sleepTimer = Timer.periodic(
      const Duration(minutes: 1),
      (_) => unawaited(_sleepInactiveTabs()),
    );
    notifyListeners();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      unawaited(engine.flushSessionStates().catchError((_) {}));
      unawaited(saveAll());
    }
    if (state == AppLifecycleState.detached) {
      unawaited(store.setBool('sessionCleanExit', true));
    }
  }

  void _restore() {
    langSetting = store.getString('langSetting') ?? 'auto';
    lang = _resolveLang(langSetting);
    searchEngine = store.getString('searchEngine') ?? 'brave';
    homeWallpaperPath = store.getString('homeWallpaper');
    wallpaperMode = store.getString('wallpaperMode') ?? 'fixed';
    wallpaperIndex = store.getInt('wallpaperIndex') ?? 0;
    if (wallpaperMode == 'autoLaunch') {
      wallpaperIndex = (wallpaperIndex + 1) % wallpaperCount;
    }
    glassBlur = store.getBool('glassBlur') ?? false;
    themeSetting = store.getString('themeSetting') ?? 'system';
    final priv = store.getJson('privacy');
    if (priv is Map) {
      for (final k in privacy.keys) {
        if (priv[k] is bool) privacy[k] = priv[k] as bool;
      }
    }
    verticalTabs = store.getBool('verticalTabs') ?? false;
    gesturesEnabled = store.getBool('gesturesEnabled') ?? true;
    dataSaverMode = store.getString('dataSaverMode') ?? 'off';
    final dsStats = store.getJson('dataSaverStats');
    if (dsStats is Map) {
      dataSaverStats = dsStats.map((k, v) => MapEntry(k.toString(), v));
    }
    textScale = (store.getDouble('textScale') ?? 1.0).clamp(0.7, 2.0);
    textReflow = store.getBool('textReflow') ?? false;
    autoplayDefault = store.getBool('autoplayDefault') ?? false;
    tabSleepMinutes = store.getInt('tabSleepMinutes') ?? 15;
    sessionRestoreEnabled = store.getBool('sessionRestoreEnabled') ?? true;
    try {
      offlinePages = decodeOfflinePages(store.getString('offlinePages') ?? '');
    } catch (_) {
      offlinePages = [];
    }
    final previousCleanExit = store.getBool('sessionCleanExit') ?? true;
    final snapshotRaw = store.getString('sessionSnapshot') ?? '';
    crashRecovered = !previousCleanExit && snapshotRaw.isNotEmpty;
    unawaited(store.setBool('sessionCleanExit', false));
    tabs = sessionRestoreEnabled
        ? _decodeList(
            store.getJson('tabs'),
            TabInfo.fromJson,
          ).where((tab) => !tab.private).toList()
        : <TabInfo>[];
    if (tabs.isEmpty && sessionRestoreEnabled && snapshotRaw.isNotEmpty) {
      try {
        final snapshot = decodeSessionSnapshot(snapshotRaw);
        tabs = snapshot.tabs
            .map(
              (t) => TabInfo(
                id: _newId(),
                url: t.url,
                title: t.title,
                container: t.container,
                group: t.group,
              ),
            )
            .toList();
        if (tabs.isNotEmpty && snapshot.activeIndex >= 0) {
          activeTabId = tabs[snapshot.activeIndex.clamp(0, tabs.length - 1)].id;
        }
      } catch (_) {
        tabs = [];
      }
    }
    if (activeTabId.isEmpty) activeTabId = store.getString('activeTabId') ?? '';
    if (tabs.isEmpty) {
      final tab = TabInfo(id: _newId());
      tabs = [tab];
      activeTabId = tab.id;
    } else if (!tabs.any((tab) => tab.id == activeTabId)) {
      activeTabId = tabs.first.id;
    }
    bookmarks = _decodeList(store.getJson('bookmarks'), Bookmark.fromJson);
    history = _decodeList(store.getJson('history'), HistoryEntry.fromJson);
    pinned = _decodeList(store.getJson('pinned'), PinnedSite.fromJson);
    // No default pinned sites: home starts empty, user pins via +.
    recentlyClosed = _decodeList(
      store.getJson('recentlyClosed'),
      TabInfo.fromJson,
    );
    containers = _decodeList(
      store.getJson('containers'),
      ContainerInfo.fromJson,
    );
    if (containers.isEmpty) {
      containers = [
        ContainerInfo(name: 'Personal', color: 0xFF007AFF),
        ContainerInfo(name: 'Work', color: 0xFFFF9500),
        ContainerInfo(name: 'Shopping', color: 0xFF34C759),
        ContainerInfo(name: 'Banking', color: 0xFFAF52DE),
      ];
    }
    final blocked = store.getJson('blockedByHost');
    if (blocked is Map) {
      blockedByHost = blocked.map(
        (k, v) => MapEntry(k.toString(), (v as num).toInt()),
      );
    }
    blockedTotal = store.getInt('blockedTotal') ?? 0;
    final cats = store.getJson('blockedCategories');
    if (cats is Map) {
      blockedCategories = cats.map(
        (host, v) => MapEntry(
          host.toString(),
          v is Map
              ? v.map((k, val) => MapEntry(k.toString(), (val as num).toInt()))
              : <String, int>{},
        ),
      );
    }
    final rules = store.getJson('siteRules');
    if (rules is Map) {
      siteRules = rules.map(
        (host, v) => MapEntry(
          host.toString(),
          v is Map
              ? v.map((k, val) => MapEntry(k.toString(), val == true))
              : <String, bool>{},
        ),
      );
    }
    final dls = store.getJson('coreDownloads');
    if (dls is List) {
      downloads = dls
          .whereType<Map>()
          .map((e) => e.map((k, v) => MapEntry(k.toString(), v)))
          .toList();
    }
  }

  List<T> _decodeList<T>(
    dynamic raw,
    T Function(Map<String, dynamic>) fromJson,
  ) {
    if (raw is! List) return [];
    return raw
        .whereType<Map>()
        .map((e) => fromJson(e.map((k, v) => MapEntry(k.toString(), v))))
        .toList();
  }

  String _resolveLang(String setting) {
    if (setting == 'ar' || setting == 'en') return setting;
    final device = ui.PlatformDispatcher.instance.locale.languageCode;
    return device == 'ar' ? 'ar' : 'en';
  }

  Future<void> saveAll() async {
    await Future.wait([
      store.setJson(
        'tabs',
        tabs.where((tab) => !tab.private).map((e) => e.toJson()).toList(),
      ),
      store.setString('activeTabId', activeTabId),
      store.setJson('bookmarks', bookmarks.map((e) => e.toJson()).toList()),
      store.setJson(
        'history',
        history.take(1000).map((e) => e.toJson()).toList(),
      ),
      store.setJson('pinned', pinned.map((e) => e.toJson()).toList()),
      store.setJson(
        'recentlyClosed',
        recentlyClosed.take(20).map((e) => e.toJson()).toList(),
      ),
      store.setJson('containers', containers.map((e) => e.toJson()).toList()),
      store.setJson('blockedByHost', blockedByHost),
      store.setInt('blockedTotal', blockedTotal),
      store.setJson('blockedCategories', blockedCategories),
      store.setJson('siteRules', siteRules),
      store.setJson('coreDownloads', downloads.take(100).toList()),
      store.setString('langSetting', langSetting),
      store.setString('searchEngine', searchEngine),
      if (homeWallpaperPath != null)
        store.setString('homeWallpaper', homeWallpaperPath!)
      else
        store.remove('homeWallpaper'),
      store.setBool('glassBlur', glassBlur),
      store.setString('wallpaperMode', wallpaperMode),
      store.setInt('wallpaperIndex', wallpaperIndex),
      store.setString('themeSetting', themeSetting),
      store.setJson('privacy', privacy),
      store.setBool('verticalTabs', verticalTabs),
      store.setBool('gesturesEnabled', gesturesEnabled),
      store.setString('dataSaverMode', dataSaverMode),
      store.setJson('dataSaverStats', dataSaverStats),
      store.setDouble('textScale', textScale),
      store.setBool('textReflow', textReflow),
      store.setBool('autoplayDefault', autoplayDefault),
      store.setInt('tabSleepMinutes', tabSleepMinutes),
      store.setBool('sessionRestoreEnabled', sessionRestoreEnabled),
      store.setString('offlinePages', encodeOfflinePages(offlinePages)),
      store.setString(
        'sessionSnapshot',
        encodeSessionSnapshot(
          tabs
              .where((tab) => !tab.private)
              .map(
                (tab) => SessionTab(
                  url: tab.url,
                  title: tab.title,
                  container: tab.container,
                  group: tab.group,
                ),
              )
              .toList(),
          tabs
              .where((tab) => !tab.private)
              .toList()
              .indexWhere((tab) => tab.id == activeTabId),
        ),
      ),
    ]);
  }

  void _saveSoon() => unawaited(saveAll());

  @override
  void dispose() {
    _sleepTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    unawaited(store.setBool('sessionCleanExit', true));
    _eventSub?.cancel();
    super.dispose();
  }

  // -------------------------------------------------------------- settings
  Future<void> setLangSetting(String setting) async {
    langSetting = setting;
    lang = _resolveLang(setting);
    notifyListeners();
    await saveAll();
  }

  Future<void> setSearchEngine(String engineName) async {
    searchEngine = engineName;
    notifyListeners();
    await saveAll();
  }

  Future<void> setHomeWallpaper(String? path) async {
    homeWallpaperPath = path;
    notifyListeners();
    await saveAll();
  }

  Future<void> setWallpaperChoice(String mode, int index) async {
    wallpaperMode = mode;
    wallpaperIndex = index % wallpaperCount;
    homeWallpaperPath = null;
    notifyListeners();
    await saveAll();
  }

  Future<void> setGlassBlur(bool value) async {
    glassBlur = value;
    notifyListeners();
    await saveAll();
  }

  Future<void> setThemeSetting(String value) async {
    themeSetting = value;
    notifyListeners();
    await saveAll();
  }

  ThemeMode get themeMode => switch (themeSetting) {
    'light' => ThemeMode.light,
    'dark' => ThemeMode.dark,
    _ => ThemeMode.system,
  };

  Future<void> setPrivacy(String key, bool value) async {
    privacy[key] = value;
    notifyListeners();
    await _applyPrivacyPrefs();
    await saveAll();
  }

  Future<void> _applyPrivacyPrefs() async {
    try {
      await engine.shieldCommand('setPrivacyPrefs', {
        'doh': privacy['doh'],
        'webrtc': privacy['webrtc'],
        'resistFingerprint': privacy['resistFingerprint'],
        'gpc': privacy['gpc'],
        'httpsUpgrade': privacy['httpsUpgrade'],
        'stripQuery': privacy['stripQuery'],
      });
    } catch (_) {
      // Shield extension may not be up yet; prefs are persisted and re-sent
      // on next launch / toggle.
    }
  }

  Future<void> _applyV11Settings() async {
    try {
      await engine.setTextScale(textScale);
    } catch (_) {}
    try {
      await engine.setAutoplayDefault(autoplayDefault);
    } catch (_) {}
    try {
      await engine.shieldCommand('setDataSaver', {'mode': dataSaverMode});
      await engine.shieldCommand('setTextReflow', {'enabled': textReflow});
      await engine.shieldCommand('setAutoplayDefault', {
        'allowed': autoplayDefault,
      });
      final stats = await engine.shieldCommand('getDataSaverStats');
      if (stats is Map && stats['dataSaver'] is Map) {
        dataSaverStats = (stats['dataSaver'] as Map).map(
          (k, v) => MapEntry(k.toString(), v),
        );
      }
    } catch (_) {
      // Shield may connect after init; settings are persisted and the
      // shield also persists its own copy.
    }
  }

  Future<void> setVerticalTabs(bool value) async {
    verticalTabs = value;
    notifyListeners();
    await saveAll();
  }

  Future<void> setGesturesEnabled(bool value) async {
    gesturesEnabled = value;
    notifyListeners();
    await saveAll();
  }

  Future<void> setDataSaverMode(String mode) async {
    dataSaverMode = mode;
    notifyListeners();
    try {
      final result = await engine.shieldCommand('setDataSaver', {'mode': mode});
      if (result is Map && result['dataSaver'] is Map) {
        dataSaverStats = (result['dataSaver'] as Map).map(
          (k, v) => MapEntry(k.toString(), v),
        );
      }
    } catch (_) {}
    await saveAll();
    notifyListeners();
  }

  Future<void> setTextScale(double value, {bool reload = false}) async {
    textScale = value.clamp(0.7, 2.0);
    notifyListeners();
    try {
      await engine.setTextScale(textScale, reload: reload);
    } catch (_) {}
    await saveAll();
  }

  Future<void> setTextReflow(bool value) async {
    textReflow = value;
    notifyListeners();
    try {
      await engine.shieldCommand('setTextReflow', {'enabled': value});
    } catch (_) {}
    await saveAll();
  }

  Future<void> setAutoplayDefault(bool value) async {
    autoplayDefault = value;
    notifyListeners();
    try {
      await engine.setAutoplayDefault(value);
      await engine.shieldCommand('setAutoplayDefault', {'allowed': value});
    } catch (_) {}
    await saveAll();
  }

  Future<void> setTabSleepMinutes(int minutes) async {
    tabSleepMinutes = minutes;
    notifyListeners();
    await saveAll();
  }

  Future<void> setSessionRestoreEnabled(bool value) async {
    sessionRestoreEnabled = value;
    notifyListeners();
    await saveAll();
  }

  void setSplitTab(String? id) {
    splitTabId = (id == null || id == activeTabId) ? null : id;
    notifyListeners();
    if (splitTabId != null) {
      unawaited(activateTab(activeTabId));
    } else {
      unawaited(engine.setActiveTabs([activeTabId]).catchError((_) {}));
    }
  }

  TabInfo? get splitTab => splitTabId == null
      ? null
      : tabs.where((tab) => tab.id == splitTabId).firstOrNull;

  Future<void> sleepTab(String id) async {
    final tab = tabs.where((e) => e.id == id).firstOrNull;
    if (tab == null || tab.sleeping || id == activeTabId || id == splitTabId) {
      return;
    }
    if (!_engineTabs.contains(id)) {
      tab.sleeping = true;
      notifyListeners();
      _saveSoon();
      return;
    }
    try {
      final result = await engine.sleepTab(id);
      final encoded = result['sessionState']?.toString() ?? '';
      if (encoded.isNotEmpty && !tab.private) tab.sessionState = encoded;
    } catch (_) {}
    _engineTabs.remove(id);
    tab.sleeping = true;
    tab.loading = false;
    notifyListeners();
    _saveSoon();
  }

  Future<void> _sleepInactiveTabs() async {
    if (tabSleepMinutes <= 0) return;
    final cutoff =
        DateTime.now().millisecondsSinceEpoch - tabSleepMinutes * 60000;
    for (final tab in List<TabInfo>.of(tabs)) {
      if (tab.id != activeTabId &&
          tab.id != splitTabId &&
          !tab.sleeping &&
          !tab.mediaPlaying &&
          tab.lastActiveMs < cutoff) {
        await sleepTab(tab.id);
      }
    }
  }

  void addOfflinePage(OfflinePage page) {
    offlinePages.removeWhere((p) => p.path == page.path);
    offlinePages.insert(0, page);
    notifyListeners();
    _saveSoon();
  }

  void removeOfflinePage(OfflinePage page) {
    offlinePages.remove(page);
    notifyListeners();
    _saveSoon();
  }

  // ------------------------------------------------------------------ tabs
  /// Opens [url] (already normalized, may be empty for a blank tab) in a new
  /// tab and makes it active.
  void openTab(
    String url, {
    bool private = false,
    String? container,
    bool appMode = false,
  }) {
    final tab = TabInfo(
      id: _newId(),
      url: url,
      private: private,
      container: container,
      loading: url.isNotEmpty,
      appMode: appMode,
    );
    tabs.add(tab);
    activeTabId = tab.id;
    notifyListeners();
    _saveSoon();
    unawaited(_createEngineTab(tab, load: url.isNotEmpty));
  }

  /// Smart address-bar input: URL or search, in a new tab.
  void openInput(String input, {bool private = false, String? container}) {
    final url = normalizeInput(input);
    if (url.isEmpty) return;
    openTab(url, private: private, container: container);
  }

  /// Navigates the active tab to smart [input] (URL or search).
  void navigateActive(String input) {
    final url = normalizeInput(input);
    if (url.isEmpty) return;
    final tab = active;
    tab.url = url;
    tab.loading = true;
    notifyListeners();
    unawaited(() async {
      await _createEngineTab(tab, load: false);
      try {
        await engine.loadUrl(tab.id, url);
      } catch (e) {
        toast('$e');
      }
    }());
  }

  Future<void> _createEngineTab(TabInfo tab, {required bool load}) async {
    if (!_engineTabs.contains(tab.id)) {
      try {
        await engine.createTab(
          tab.id,
          private: tab.private,
          container: tab.container,
          sessionState: tab.private || tab.sessionState.isEmpty
              ? null
              : tab.sessionState,
          desktopMode: rulesFor(tab.host)['desktop'] ?? false,
        );
        _engineTabs.add(tab.id);
      } catch (_) {
        return; // engine not ready; BrowserScreen retries on activation
      }
    }
    try {
      final activeIds = <String>{
        if (activeTabId.isNotEmpty) activeTabId,
        if (splitTabId != null) splitTabId!,
        tab.id,
      }.toList();
      await engine.setActiveTabs(activeIds);
      final restored = !tab.private && tab.sessionState.isNotEmpty;
      if (load && tab.url.isNotEmpty && !restored) {
        await engine.loadUrl(tab.id, tab.url);
      }
    } catch (_) {}
  }

  /// Ensures the engine session for [tab] exists and is active (called by
  /// BrowserScreen when shown / when switching tabs).
  Future<void> activateTab(String id) async {
    activeTabId = id;
    final tab = tabs.where((e) => e.id == id).firstOrNull;
    if (tab != null) {
      tab.sleeping = false;
      tab.lastActiveMs = DateTime.now().millisecondsSinceEpoch;
    }
    notifyListeners();
    _saveSoon();
    if (tab == null) return;
    final fresh = !_engineTabs.contains(id);
    await _createEngineTab(tab, load: fresh && tab.url.isNotEmpty);
    final split = splitTab;
    if (split != null && split.id != id) {
      split.sleeping = false;
      split.lastActiveMs = DateTime.now().millisecondsSinceEpoch;
      await _createEngineTab(
        split,
        load: !_engineTabs.contains(split.id) && split.url.isNotEmpty,
      );
      try {
        await engine.setActiveTabs([id, split.id]);
      } catch (_) {}
    }
  }

  void closeTab(String id) {
    final idx = tabs.indexWhere((e) => e.id == id);
    if (idx < 0) return;
    final tab = tabs.removeAt(idx);
    if (!tab.private && tab.url.isNotEmpty) {
      recentlyClosed.insert(0, tab);
      recentlyClosed = recentlyClosed.take(20).toList();
    }
    _engineTabs.remove(id);
    if (splitTabId == id) splitTabId = null;
    unawaited(engine.closeTab(id).catchError((_) {}));
    if (tabs.isEmpty) {
      final blank = TabInfo(id: _newId());
      tabs = [blank];
      activeTabId = blank.id;
    } else if (activeTabId == id) {
      activeTabId = tabs[idx.clamp(0, tabs.length - 1)].id;
      unawaited(activateTab(activeTabId));
    }
    notifyListeners();
    _saveSoon();
  }

  /// Close every normal tab; private tabs stay open (stated in the UI).
  void closeAllNormalTabs() {
    final closing = tabs.where((e) => !e.private).toList();
    if (closing.isEmpty) return;
    for (final tab in closing) {
      if (tab.url.isNotEmpty) recentlyClosed.insert(0, tab);
      _engineTabs.remove(tab.id);
      unawaited(engine.closeTab(tab.id).catchError((_) {}));
    }
    recentlyClosed = recentlyClosed.take(20).toList();
    tabs = tabs.where((e) => e.private).toList();
    splitTabId = null;
    if (tabs.isEmpty) {
      final blank = TabInfo(id: _newId());
      tabs = [blank];
      activeTabId = blank.id;
    } else if (!tabs.any((e) => e.id == activeTabId)) {
      activeTabId = tabs.first.id;
      unawaited(activateTab(activeTabId));
    }
    notifyListeners();
    _saveSoon();
  }

  void duplicateTab(String id) {
    final tab = tabs.where((e) => e.id == id).firstOrNull;
    if (tab == null) return;
    openTab(tab.url, private: tab.private, container: tab.container);
    active.group = tab.group;
    notifyListeners();
    _saveSoon();
  }

  void restoreClosed(TabInfo tab) {
    recentlyClosed.remove(tab);
    openTab(tab.url, container: tab.container);
    active.group = tab.group;
    active.title = tab.title;
    notifyListeners();
    _saveSoon();
  }

  void clearRecentlyClosed() {
    recentlyClosed = [];
    notifyListeners();
    _saveSoon();
  }

  void setTabGroup(String id, String? group) {
    final tab = tabs.where((e) => e.id == id).firstOrNull;
    if (tab == null) return;
    tab.group = (group == null || group.trim().isEmpty) ? null : group.trim();
    notifyListeners();
    _saveSoon();
  }

  /// Moves a tab to another container. Container identity is bound to the
  /// engine session, so the session is recreated and the page reloaded.
  Future<void> setTabContainer(String id, String? container) async {
    final tab = tabs.where((e) => e.id == id).firstOrNull;
    if (tab == null || tab.container == container) return;
    tab.container = container;
    notifyListeners();
    _saveSoon();
    if (_engineTabs.remove(id)) {
      try {
        await engine.closeTab(id);
      } catch (_) {}
      await _createEngineTab(tab, load: tab.url.isNotEmpty);
    }
  }

  Color containerColor(String? name) {
    if (name == null) return NLColors.palette.first;
    for (final c in containers) {
      if (c.name == name) return Color(c.color);
    }
    return NLColors.palette[name.hashCode.abs() % NLColors.palette.length];
  }

  // ------------------------------------------------------- bookmarks/history
  bool isBookmarked(String url) => bookmarks.any((b) => b.url == url);

  void toggleBookmark(String title, String url) {
    if (url.isEmpty) return;
    if (isBookmarked(url)) {
      bookmarks.removeWhere((b) => b.url == url);
      toast(t('bookmarkRemoved'));
    } else {
      bookmarks.insert(
        0,
        Bookmark(title: title.isEmpty ? url : title, url: url),
      );
      toast(t('bookmarked'));
    }
    notifyListeners();
    _saveSoon();
  }

  void addBookmark(String title, String url) {
    final normalized = normalizeInput(url);
    if (normalized.isEmpty || isBookmarked(normalized)) return;
    bookmarks.insert(
      0,
      Bookmark(title: title.isEmpty ? normalized : title, url: normalized),
    );
    notifyListeners();
    _saveSoon();
  }

  void removeBookmark(Bookmark b) {
    bookmarks.remove(b);
    notifyListeners();
    _saveSoon();
  }

  void removeHistory(HistoryEntry e) {
    history.remove(e);
    notifyListeners();
    _saveSoon();
  }

  void clearHistory() {
    history = [];
    notifyListeners();
    _saveSoon();
    toast(t('historyCleared'));
  }

  void addPinned(String title, String url) {
    final normalized = normalizeInput(url);
    if (normalized.isEmpty) return;
    if (pinned.any((p) => p.url == normalized)) return;
    pinned.add(
      PinnedSite(
        title: title.isEmpty
            ? (Uri.tryParse(normalized)?.host ?? normalized)
            : title,
        url: normalized,
      ),
    );
    notifyListeners();
    _saveSoon();
    toast(t('pinnedAdded'));
  }

  void removePinned(PinnedSite p) {
    pinned.remove(p);
    notifyListeners();
    _saveSoon();
  }

  // ------------------------------------------------------------- site rules
  Map<String, bool> rulesFor(String host) => {
    'enabled': true,
    'aggressive': false,
    'cookies': true,
    'scripts': false,
    'dark': false,
    'desktop': false,
    'autoplay': autoplayDefault,
    ...?siteRules[host],
  };

  Future<void> setSiteRule(String host, String key, bool value) async {
    if (host.isEmpty) return;
    final rules = rulesFor(host)..[key] = value;
    siteRules[host] = rules;
    notifyListeners();
    _saveSoon();
    try {
      await engine.shieldCommand('setSiteRule', {'host': host, ...rules});
      if (key == 'aggressive') {
        await engine.shieldCommand('setAggressive', {
          'host': host,
          'enabled': value,
        });
      }
      if (key == 'dark') {
        await engine.shieldCommand('setDarkMode', {
          'host': host,
          'enabled': value,
        });
      }
      if (key == 'autoplay') {
        await engine.setSitePermission(
          host,
          'autoplay',
          value ? 'allow' : 'deny',
        );
      }
      if (key == 'desktop') {
        for (final tab in tabs.where((t) => t.host == host)) {
          if (_engineTabs.contains(tab.id)) {
            await engine.setDesktopMode(tab.id, value);
          }
        }
      }
    } catch (_) {
      // Persisted; re-applied by shield on next page load from its storage.
    }
  }

  int blockedFor(String host) => blockedByHost[host] ?? 0;

  // ------------------------------------------------------------ URL smarts
  String searchUrl(String query) {
    final q = Uri.encodeQueryComponent(query);
    return searchEngine == 'duckduckgo'
        ? 'https://duckduckgo.com/?q=$q'
        : 'https://search.brave.com/search?q=$q';
  }

  /// Turns address-bar input into a URL: explicit scheme, host-like input,
  /// localhost/IP, otherwise a search on the chosen engine.
  String normalizeInput(String input) {
    final s = input.trim();
    if (s.isEmpty) return '';
    if (RegExp(r'^[a-zA-Z][a-zA-Z0-9+.-]*://').hasMatch(s) ||
        s.startsWith('about:') ||
        s.startsWith('data:')) {
      return s;
    }
    final hostLike =
        !s.contains(' ') &&
            (s.contains('.') || s.startsWith('localhost')) &&
            RegExp(r'^[^\s]+\.[a-zA-Z]{2,}([/:?#].*)?$').hasMatch(s) ||
        RegExp(r'^localhost(:\d+)?([/?#].*)?$').hasMatch(s) ||
        RegExp(r'^\d{1,3}(\.\d{1,3}){3}(:\d+)?([/?#].*)?$').hasMatch(s);
    if (hostLike) return 'https://$s';
    return searchUrl(s);
  }

  // ------------------------------------------------------------------ toast
  OverlayEntry? _toastEntry;
  Timer? _toastTimer;

  /// Glass toast (no Material SnackBar, per theme rules).
  void toast(String msg) {
    final overlay = navigatorKey.currentState?.overlay;
    if (overlay == null) return;
    _toastTimer?.cancel();
    _toastEntry?.remove();
    _toastEntry = OverlayEntry(
      builder: (context) => Positioned(
        left: 24,
        right: 24,
        bottom: 110,
        child: IgnorePointer(
          child: Directionality(
            textDirection: rtl ? TextDirection.rtl : TextDirection.ltr,
            child: GlassSurface(
              radius: 18,
              tintAlpha: glassBlur ? 0.85 : 0.98,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              child: Text(
                msg,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
          ),
        ),
      ),
    );
    overlay.insert(_toastEntry!);
    _toastTimer = Timer(const Duration(milliseconds: 2600), () {
      _toastEntry?.remove();
      _toastEntry = null;
    });
  }

  // ---------------------------------------------------------- engine events
  TabInfo? _tabById(String? id) =>
      id == null ? null : tabs.where((e) => e.id == id).firstOrNull;

  void _onEvent(Map<String, dynamic> e) {
    final type = e['type']?.toString() ?? '';
    final tab = _tabById(e['tabId']?.toString());
    switch (type) {
      case 'pageStart':
        if (tab != null) {
          tab.loading = true;
          tab.progress = 5;
          final url = e['url']?.toString() ?? '';
          if (url.isNotEmpty) tab.url = url;
        }
      case 'progress':
        if (tab != null) {
          tab.progress = (e['value'] as num?)?.toInt().clamp(0, 100) ?? 0;
          tab.loading = tab.progress < 100;
        }
      case 'urlChanged':
        if (tab != null) {
          final url = e['url']?.toString() ?? '';
          if (url.isNotEmpty && url != tab.url) {
            tab.url = url;
            tab.recordNavigation(url);
            _saveSoon();
          }
        }
      case 'titleChanged':
        if (tab != null) {
          tab.title = e['title']?.toString() ?? tab.title;
          _saveSoon();
        }
      case 'pageFinish':
        if (tab != null) {
          tab.loading = false;
          tab.progress = 100;
          final url = e['url']?.toString() ?? tab.url;
          tab.url = url;
          tab.recordNavigation(url);
          final title = e['title']?.toString() ?? '';
          if (title.isNotEmpty) tab.title = title;
          if (!tab.private && url.isNotEmpty && !url.startsWith('about:')) {
            history.removeWhere((h) => h.url == url);
            history.insert(
              0,
              HistoryEntry(
                title: tab.title.isEmpty ? url : tab.title,
                url: url,
                ts: DateTime.now().millisecondsSinceEpoch,
              ),
            );
            history = history.take(1000).toList();
          }
          _saveSoon();
        }
      case 'blocked':
        final host = e['host']?.toString() ?? tab?.host ?? '';
        final count = (e['count'] as num?)?.toInt() ?? 1;
        final category = e['category']?.toString() ?? 'other';
        if (host.isNotEmpty) {
          blockedByHost[host] = (blockedByHost[host] ?? 0) + count;
          final cats = blockedCategories.putIfAbsent(host, () => {});
          cats[category] = (cats[category] ?? 0) + count;
        }
        blockedTotal += count;
        _saveSoon();
      case 'downloadStarted':
        downloads.insert(0, {
          'id': e['id'],
          'url': e['url'],
          'filename': e['filename'],
          'total': e['total'],
          'downloaded': 0,
          'status': 'downloading',
        });
        toast(t('downloadStarted'));
        _saveSoon();
      case 'downloadProgress':
        final d = downloads.where((x) => x['id'] == e['id']).firstOrNull;
        if (d != null) {
          d['downloaded'] = e['downloaded'];
          d['total'] = e['total'];
          d['speedBps'] = e['speedBps'];
        }
      case 'downloadDone':
        final d = downloads.where((x) => x['id'] == e['id']).firstOrNull;
        if (d != null) {
          d['status'] = 'done';
          d['path'] = e['path'];
        }
        toast(t('downloadDone'));
        _saveSoon();
      case 'downloadError':
        final d = downloads.where((x) => x['id'] == e['id']).firstOrNull;
        if (d != null) d['status'] = 'error';
        toast('${t('downloadFailed')}: ${e['message'] ?? ''}');
        _saveSoon();
      case 'newTabRequest':
        final url = e['url']?.toString() ?? '';
        if (url.isNotEmpty) {
          openTab(
            url,
            private: tab?.private ?? false,
            container: tab?.container,
          );
          _pushBrowser();
        }
      case 'externalUrl':
        final url = e['url']?.toString() ?? '';
        if (url.isNotEmpty) {
          openTab(url);
          _pushBrowser();
        }
      case 'mediaDetected':
        if (tab != null && e['items'] is List) {
          tab.mediaItems = (e['items'] as List)
              .whereType<Map>()
              .map((m) => m.map((k, v) => MapEntry(k.toString(), v)))
              .toList();
        }
      case 'loginForm':
        _promptSavePassword(
          e['host']?.toString() ?? tab?.host ?? '',
          e['username']?.toString() ?? '',
        );
      case 'fullscreen':
        fullscreen = e['on'] == true;
      case 'loadError':
        if (tab != null) tab.loading = false;
        final msg = e['message']?.toString() ?? '';
        toast(msg.isEmpty ? t('loadFailed') : '${t('loadFailed')}: $msg');
      default:
        return; // unknown event: no rebuild
    }
    notifyListeners();
  }

  void _pushBrowser() {
    // Deferred import cycle avoidance: screens_core registers this hook.
    onOpenBrowser?.call();
  }

  /// Set by screens_core (NetlineShell) to push the BrowserScreen.
  VoidCallback? onOpenBrowser;

  void _promptSavePassword(String host, String username) {
    final context = navigatorKey.currentContext;
    if (context == null || host.isEmpty) return;
    pendingLogin = {'host': host, 'username': username};
    showGlassSheet<void>(
      context,
      (sheetContext) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            t('savePasswordTitle'),
            style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 6),
          Text(
            '${t('savePasswordBody')}\n$host${username.isEmpty ? '' : ' · $username'}',
            style: TextStyle(color: NLColors.secondaryLabel(sheetContext)),
          ),
          const SizedBox(height: 16),
          Pressable(
            onTap: () {
              Navigator.of(sheetContext).pop();
              navigatorKey.currentState?.push(
                SpringPage(builder: (_) => PasswordsScreen(state: this)),
              );
            },
            child: Container(
              height: 50,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: NLColors.accent(sheetContext),
                borderRadius: BorderRadius.circular(14),
              ),
              child: Text(
                t('save'),
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 17,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
          const SizedBox(height: 8),
          Pressable(
            onTap: () {
              pendingLogin = null;
              Navigator.of(sheetContext).pop();
            },
            child: Container(
              height: 50,
              alignment: Alignment.center,
              child: Text(
                t('notNow'),
                style: TextStyle(
                  fontSize: 17,
                  color: NLColors.accent(sheetContext),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
