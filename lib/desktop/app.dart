// Netline desktop shell (Linux): top/vertical tabs, toolbar + address
// bar, side panels, home page, shortcuts, context menus. Distinct from
// the Android UI; shares pure Dart logic (blocklist matching helpers,
// OTP, crypto envelope, V2Ray model) with the mobile app.
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../features/logic.dart'
    show estimatedBytesSaved, estimatedTimeSaved, formatBytes,
        formatDurationShort;
import '../features/vpn_model.dart';
import 'blocklist.dart';
import 'engine.dart';
import 'mail.dart';
import 'mail_config.dart';
import 'store.dart';
import 'strings.dart';
import 'url_util.dart';
import 'vault.dart';
import 'vpn.dart';

// Netline identity: deep navy + teal + gold (falcon logo).
const _navy = Color(0xFF071826);
const _navy2 = Color(0xFF0E2A3F);
const _teal = Color(0xFF2DD4BF);
const _gold = Color(0xFFE8B34B);

enum Panel { none, shield, bookmarks, history, passwords, mail, vpn,
    downloads, settings }

class _Tab {
  _Tab(this.id, {this.url = ''});
  final int id;
  String url; // '' = home page (Flutter), else web page (WebKitGTK)
  String title = '';
  bool loading = false;
  double progress = 0;
  bool canBack = false;
  bool canForward = false;
  int blocked = 0;
  double zoom = 1.0;
  bool get isHome => url.isEmpty;
  String get displayTitle => title.isNotEmpty
      ? title
      : (isHome ? 'Netline' : hostOfUrl(url));
}

class _Download {
  _Download(this.path, this.filename);
  String path;
  String filename;
  double progress = 0;
  String state = 'started';
}

class NetlineDesktopApp extends StatefulWidget {
  const NetlineDesktopApp({super.key});
  @override
  State<NetlineDesktopApp> createState() => _NetlineDesktopAppState();
}

class _NetlineDesktopAppState extends State<NetlineDesktopApp> {
  final _engine = DesktopEngine();
  final _settings = DesktopSettings();
  bool _loaded = false;
  DStrings get s => DStrings(_settings.resolvedLang);
  bool get _dark => _settings.theme != 'light';

  final List<_Tab> _tabs = [];
  int _nextTabId = 1;
  int _activeId = -1;
  final List<String> _closedUrls = [];
  Panel _panel = Panel.none;
  bool _findVisible = false;
  int _findCount = -1;
  final _addressCtrl = TextEditingController();
  final _addressFocus = FocusNode();
  final _findCtrl = TextEditingController();
  final _webAreaKey = GlobalKey();
  int _modalOpen = 0;
  Rect? _lastBounds;
  bool _lastVisible = false;

  List<Bookmark> _bookmarks = [];
  List<HistoryEntry> _history = [];
  final List<_Download> _downloads = [];
  bool _shieldOn = true;
  bool _shieldFilterOk = true;
  Map<String, String> _versions = {};
  String? _tlsHost;
  int _tlsTab = -1;

  final _vault = PasswordVault();
  bool _vaultExists = false;
  late final MailTmClient _mail = MailTmClient(onRateLimited: () {
    if (mounted) _snack(s.t('mailRate'));
  });
  List<MailMessage> _mailMessages = [];
  bool _mailBusy = false;
  final _mailConfigStore = MailConfigStore();
  bool _mailEditingProvider = false;

  final _vpnStore = VpnStore();
  late final XrayManager _xray = XrayManager(onChanged: _onXrayChanged);
  bool _vpnDesired = false;
  final Map<String, int?> _pings = {};

  Timer? _saveTimer;
  _Tab? get _active {
    for (final t in _tabs) {
      if (t.id == _activeId) return t;
    }
    return _tabs.isEmpty ? null : _tabs.first;
  }

  @override
  void initState() {
    super.initState();
    _engine.onEvent = _onEngineEvent;
    _bootstrap();
  }

  Future<void> _bootstrap() async {
    final rawSettings = await readJsonFile('settings.json');
    if (rawSettings is Map) {
      final loaded =
          DesktopSettings.fromJson(Map<String, dynamic>.from(rawSettings));
      _settings
        ..language = loaded.language
        ..theme = loaded.theme
        ..searchEngine = loaded.searchEngine
        ..shieldDefault = loaded.shieldDefault
        ..verticalTabs = loaded.verticalTabs
        ..restoreSession = loaded.restoreSession
        ..killSwitch = loaded.killSwitch
        ..dnsId = loaded.dnsId
        ..blockedTotal = loaded.blockedTotal;
    }
    _shieldOn = _settings.shieldDefault;
    final rawBookmarks = await readJsonFile('bookmarks.json');
    if (rawBookmarks is List) {
      _bookmarks = [
        for (final b in rawBookmarks)
          Bookmark.fromJson(Map<String, dynamic>.from(b as Map)),
      ];
    }
    final rawHistory = await readJsonFile('history.json');
    if (rawHistory is List) {
      _history = [
        for (final h in rawHistory)
          HistoryEntry.fromJson(Map<String, dynamic>.from(h as Map)),
      ];
    }
    await _vpnStore.load();
    _vaultExists = await _vault.exists();
    _versions = await _engine.versions();
    await _engine.setShield(_shieldOn, kBlockDomains);

    List<String> restore = [];
    if (_settings.restoreSession) {
      final session = await readJsonFile('session.json');
      if (session is List) {
        restore = [for (final u in session) u.toString()]
            .where((u) => u.isNotEmpty)
            .take(30)
            .toList();
      }
    }
    if (restore.isEmpty) {
      await _newTab();
    } else {
      for (final url in restore) {
        await _newTab(url: url, activate: false);
      }
      _activate(_tabs.first.id);
    }
    // Temp mail: only if the user configured their own provider.
    _mail.config = await _mailConfigStore.load();
    unawaited(_restoreMail());
    if (mounted) setState(() => _loaded = true);
    _syncBoundsSoon();
  }

  Future<void> _restoreMail() async {
    try {
      if (await _mail.restore() && mounted) {
        _mailMessages = await _mail.messages();
        if (mounted) setState(() {});
      }
    } catch (_) {
      // No saved mailbox / offline: panel offers creation instead.
    }
  }

  @override
  void dispose() {
    _saveTimer?.cancel();
    unawaited(_xray.stop());
    super.dispose();
  }

  // ------------------------------------------------------------ tabs -----

  Future<void> _newTab({String? url, bool activate = true}) async {
    final tab = _Tab(_nextTabId++, url: url ?? '');
    _tabs.add(tab);
    await _engine.createTab(tab.id, url: url);
    if (activate) {
      _activate(tab.id);
    } else if (mounted) {
      setState(() {});
    }
    _saveSessionSoon();
  }

  void _activate(int id) {
    _activeId = id;
    final tab = _active;
    _addressCtrl.text = tab?.url ?? '';
    unawaited(_engine.setActiveTab(id));
    if (mounted) setState(() {});
    _syncBoundsSoon();
  }

  Future<void> _closeTab(int id) async {
    final index = _tabs.indexWhere((t) => t.id == id);
    if (index < 0) return;
    final tab = _tabs.removeAt(index);
    if (tab.url.isNotEmpty) _closedUrls.add(tab.url);
    await _engine.closeTab(id);
    if (_tabs.isEmpty) {
      await _newTab();
    } else if (_activeId == id) {
      _activate(_tabs[index.clamp(0, _tabs.length - 1)].id);
    } else if (mounted) {
      setState(() {});
    }
    _saveSessionSoon();
  }

  void _navigate(String raw) {
    final tab = _active;
    if (tab == null) return;
    final url = normalizeInput(raw, engineById(_settings.searchEngine));
    tab.url = url;
    tab.blocked = 0;
    _addressCtrl.text = url;
    unawaited(_engine.loadUrl(tab.id, url));
    setState(() {});
    _syncBoundsSoon();
    _saveSessionSoon();
  }

  void _goHome() {
    final tab = _active;
    if (tab == null) return;
    tab.url = '';
    tab.title = '';
    _addressCtrl.text = '';
    setState(() {});
    _syncBoundsSoon();
    _saveSessionSoon();
  }

  // --------------------------------------------------------- geometry ----

  void _syncBoundsSoon() {
    WidgetsBinding.instance.addPostFrameCallback((_) => _syncBounds());
  }

  void _syncBounds() {
    final ctx = _webAreaKey.currentContext;
    if (ctx == null) return;
    final box = ctx.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return;
    final origin = box.localToGlobal(Offset.zero);
    final rect = origin & box.size;
    final tab = _active;
    final visible = tab != null && !tab.isHome && _modalOpen == 0;
    if (rect == _lastBounds && visible == _lastVisible) return;
    _lastBounds = rect;
    _lastVisible = visible;
    unawaited(_engine.setBounds(rect.left, rect.top, rect.width, rect.height,
        visible: visible));
  }

  /// All dialogs go through here so the native web view hides underneath
  /// (it is a real GTK widget above the Flutter surface).
  Future<T?> _dialog<T>(WidgetBuilder builder) async {
    _modalOpen++;
    _lastVisible = !_lastVisible; // force resync
    _syncBoundsSoon();
    try {
      return await showDialog<T>(
          context: context, builder: builder);
    } finally {
      _modalOpen--;
      _lastVisible = !_lastVisible;
      _syncBoundsSoon();
    }
  }

  void _snack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  // ------------------------------------------------------------- events --

  void _onEngineEvent(EngineEvent e) {
    if (!mounted) return;
    _Tab? tab;
    for (final t in _tabs) {
      if (t.id == e.id) tab = t;
    }
    switch (e.type) {
      case 'nav':
        if (tab != null && !tab.isHome) {
          tab.url = e.url.isEmpty ? tab.url : e.url;
          if (e.title.isNotEmpty) tab.title = e.title;
          tab.canBack = e.data['canBack'] == true;
          tab.canForward = e.data['canForward'] == true;
          tab.loading = e.data['loading'] == true;
          tab.progress = (e.data['progress'] as num?)?.toDouble() ?? 0;
          if (tab.id == _activeId && !_addressFocus.hasFocus) {
            _addressCtrl.text = tab.url;
          }
        }
        setState(() {});
      case 'loading':
        if (tab != null) {
          tab.progress = (e.data['progress'] as num?)?.toDouble() ?? 0;
          tab.loading = e.data['loading'] == true;
          if (tab.id == _activeId) setState(() {});
        }
      case 'loadFinished':
        if (tab != null) {
          tab.loading = false;
          tab.progress = 1;
          if (e.title.isNotEmpty) tab.title = e.title;
          if (isWebUrl(tab.url)) _recordHistory(tab);
          setState(() {});
          _saveSessionSoon();
        }
      case 'loadFailed':
        if (tab != null) {
          tab.loading = false;
          setState(() {});
          if (tab.id == _activeId) {
            _snack('${s.t('loadFailed')}: ${e.data['error'] ?? ''}');
          }
        }
      case 'blocked':
        final reason = e.data['reason']?.toString();
        if (reason == 'killSwitch') {
          _snack(s.t('killSwitchActive'));
        } else {
          if (tab != null) tab.blocked++;
          _settings.blockedTotal++;
          _saveSettingsSoon();
          if (tab?.id == _activeId || _panel == Panel.shield) {
            setState(() {});
          }
        }
      case 'newTab':
        if (e.url.isNotEmpty) unawaited(_newTab(url: e.url));
      case 'download':
        _onDownloadEvent(e);
      case 'tlsError':
        setState(() {
          _tlsHost = e.data['host']?.toString();
          _tlsTab = e.id;
        });
      case 'permissionDenied':
        _snack(s.t('permissionDenied'));
      case 'shieldReady':
        setState(() => _shieldFilterOk = e.data['ok'] == true);
      case 'findResult':
        setState(() => _findCount = (e.data['count'] as num?)?.toInt() ?? 0);
      case 'shortcut':
        _onShortcut(e.data['name']?.toString() ?? '',
            index: (e.data['index'] as num?)?.toInt() ?? -1);
    }
  }

  void _onDownloadEvent(EngineEvent e) {
    final state = e.data['state']?.toString() ?? '';
    final path = e.data['path']?.toString() ?? '';
    var dl = _downloads.where((d) => d.path == path).firstOrNull;
    if (dl == null && path.isNotEmpty) {
      dl = _Download(path, e.data['filename']?.toString() ??
          path.split('/').last);
      _downloads.insert(0, dl);
    }
    if (dl != null) {
      dl.state = state;
      dl.progress = (e.data['progress'] as num?)?.toDouble() ?? dl.progress;
      if (state == 'finished') dl.progress = 1;
    }
    if (state == 'started') _snack(s.t('downloadStarted'));
    if (state == 'finished') _snack('${s.t('downloadDone')}: ${dl?.filename}');
    setState(() {});
  }

  void _recordHistory(_Tab tab) {
    if (_history.isNotEmpty && _history.first.url == tab.url) {
      _history.first.title = tab.title;
    } else {
      _history.insert(
          0,
          HistoryEntry(
              title: tab.title,
              url: tab.url,
              at: DateTime.now().millisecondsSinceEpoch));
      if (_history.length > 2000) {
        _history = _history.sublist(0, 2000);
      }
    }
    _saveSoon('history.json', [for (final h in _history) h.toJson()]);
  }

  // ---------------------------------------------------------- shortcuts --

  void _onShortcut(String name, {int index = -1}) {
    final tab = _active;
    switch (name) {
      case 'newTab':
        unawaited(_newTab());
      case 'closeTab':
        if (tab != null) unawaited(_closeTab(tab.id));
      case 'reopenTab':
        if (_closedUrls.isNotEmpty) {
          unawaited(_newTab(url: _closedUrls.removeLast()));
        }
      case 'focusAddress':
        _addressFocus.requestFocus();
        _addressCtrl.selection = TextSelection(
            baseOffset: 0, extentOffset: _addressCtrl.text.length);
      case 'find':
        setState(() => _findVisible = true);
      case 'reload':
        if (tab != null && !tab.isHome) unawaited(_engine.reload(tab.id));
      case 'reloadBypassCache':
        if (tab != null && !tab.isHome) {
          unawaited(_engine.reload(tab.id, bypassCache: true));
        }
      case 'bookmark':
        _toggleBookmark();
      case 'history':
        setState(() => _panel = Panel.history);
        _syncBoundsSoon();
      case 'print':
        if (tab != null && !tab.isHome) unawaited(_engine.printPage(tab.id));
      case 'inspector':
        if (tab != null && !tab.isHome) {
          unawaited(_engine.showInspector(tab.id));
        }
      case 'fullscreen':
        unawaited(_engine.toggleFullscreen());
      case 'nextTab':
        _cycleTab(1);
      case 'prevTab':
        _cycleTab(-1);
      case 'zoomIn':
        _zoomBy(0.1);
      case 'zoomOut':
        _zoomBy(-0.1);
      case 'zoomReset':
        _setZoom(1.0);
      case 'tabIndex':
        if (index >= 0 && index < _tabs.length) _activate(_tabs[index].id);
    }
  }

  void _cycleTab(int delta) {
    if (_tabs.length < 2) return;
    final i = _tabs.indexWhere((t) => t.id == _activeId);
    _activate(_tabs[(i + delta) % _tabs.length].id);
  }

  void _zoomBy(double delta) {
    final tab = _active;
    if (tab == null) return;
    _setZoom((tab.zoom + delta).clamp(0.3, 3.0));
  }

  void _setZoom(double zoom) {
    final tab = _active;
    if (tab == null) return;
    tab.zoom = zoom;
    unawaited(_engine.setZoom(tab.id, zoom));
    setState(() {});
  }

  // ----------------------------------------------------------- bookmarks -

  bool get _isBookmarked {
    final url = _active?.url ?? '';
    return url.isNotEmpty && _bookmarks.any((b) => b.url == url);
  }

  void _toggleBookmark() {
    final tab = _active;
    if (tab == null || tab.isHome) return;
    if (_isBookmarked) {
      _bookmarks.removeWhere((b) => b.url == tab.url);
    } else {
      _bookmarks.insert(
          0, Bookmark(title: tab.displayTitle, url: tab.url));
      _snack(s.t('bookmarked'));
    }
    _saveSoon('bookmarks.json', [for (final b in _bookmarks) b.toJson()],
        immediate: true);
    setState(() {});
  }

  // -------------------------------------------------------------- saving -

  void _saveSoon(String name, Object value, {bool immediate = false}) {
    if (immediate) {
      unawaited(writeJsonFile(name, value));
      return;
    }
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(milliseconds: 600), () {
      unawaited(writeJsonFile('settings.json', _settings.toJson()));
      unawaited(writeJsonFile(name, value));
    });
  }

  void _saveSettingsSoon() =>
      _saveSoon('settings.json', _settings.toJson());
  void _saveSessionSoon() => _saveSoon(
      'session.json', [for (final t in _tabs) t.url]);

  // ----------------------------------------------------------------- VPN -

  void _onXrayChanged() {
    if (!mounted) return;
    unawaited(_applyVpnRouting());
    setState(() {});
  }

  /// Proxy + kill-switch routing. Fail closed: while VPN is desired but
  /// the core is not up, WebKit points at a dead SOCKS port AND native
  /// policy blocks navigation (when kill switch is enabled).
  Future<void> _applyVpnRouting() async {
    if (_xray.isRunning) {
      await _engine.setKillSwitch(false);
      await _engine.setProxy(_xray.socksUri);
    } else if (_vpnDesired && _settings.killSwitch) {
      await _engine.setProxy(_xray.killSwitchUri);
      await _engine.setKillSwitch(true);
    } else if (_vpnDesired) {
      await _engine.setKillSwitch(false);
      await _engine.setProxy('');
    } else {
      await _engine.setKillSwitch(false);
      await _engine.setProxy('');
    }
  }

  bool get _killSwitchBlocking =>
      _vpnDesired && !_xray.isRunning && _settings.killSwitch;

  Future<void> _vpnConnect(VpnServer server) async {
    _vpnDesired = true;
    _vpnStore.selectedId = server.id;
    unawaited(_vpnStore.save());
    await _applyVpnRouting(); // block leaks while starting
    final dns = kDnsChoices
        .firstWhere((d) => d.id == _settings.dnsId,
            orElse: () => kDnsChoices.first)
        .servers;
    final ok = await _xray.start(server, dns);
    if (!ok && mounted) {
      _snack(_xray.lastError == 'xray-missing'
          ? s.t('xrayMissing')
          : 'Xray: ${_xray.lastError ?? ''}');
    }
    await _applyVpnRouting();
    if (mounted) setState(() {});
  }

  Future<void> _vpnDisconnect() async {
    _vpnDesired = false;
    await _xray.stop();
    await _applyVpnRouting();
    if (mounted) setState(() {});
  }

  // --------------------------------------------------------------- build -

  @override
  Widget build(BuildContext context) {
    final lang = _settings.resolvedLang;
    final theme = ThemeData(
      useMaterial3: true,
      brightness: _dark ? Brightness.dark : Brightness.light,
      colorScheme: _dark
          ? const ColorScheme.dark(
              primary: _teal,
              secondary: _gold,
              surface: _navy2,
              onSurface: Color(0xFFE8F2F5),
            )
          : const ColorScheme.light(
              primary: Color(0xFF0F766E),
              secondary: Color(0xFFB45309),
              surface: Color(0xFFF4F8FA),
              onSurface: Color(0xFF10222E),
            ),
      scaffoldBackgroundColor: _dark ? _navy : const Color(0xFFEAF2F5),
      fontFamily: lang == 'ar' ? 'PlexArabic' : 'Inter',
      fontFamilyFallback: const ['PlexArabic', 'Inter'],
    );
    return MaterialApp(
      title: 'Netline',
      debugShowCheckedModeBanner: false,
      theme: theme,
      home: Directionality(
        textDirection: lang == 'ar' ? TextDirection.rtl : TextDirection.ltr,
        child: Builder(builder: (context) => _shell(context)),
      ),
    );
  }

  Widget _shell(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final compact = size.width < 760;
    final vertical = _settings.verticalTabs && size.width >= 900;
    _syncBoundsSoon();
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyT, control: true): () =>
            _onShortcut('newTab'),
        const SingleActivator(LogicalKeyboardKey.keyW, control: true): () =>
            _onShortcut('closeTab'),
        const SingleActivator(LogicalKeyboardKey.keyL, control: true): () =>
            _onShortcut('focusAddress'),
        const SingleActivator(LogicalKeyboardKey.keyF, control: true): () =>
            _onShortcut('find'),
        const SingleActivator(LogicalKeyboardKey.keyR, control: true): () =>
            _onShortcut('reload'),
        const SingleActivator(LogicalKeyboardKey.keyR,
            control: true, shift: true): () =>
            _onShortcut('reloadBypassCache'),
        const SingleActivator(LogicalKeyboardKey.keyD, control: true): () =>
            _onShortcut('bookmark'),
        const SingleActivator(LogicalKeyboardKey.keyH, control: true): () =>
            _onShortcut('history'),
        const SingleActivator(LogicalKeyboardKey.keyP, control: true): () =>
            _onShortcut('print'),
        const SingleActivator(LogicalKeyboardKey.tab, control: true): () =>
            _onShortcut('nextTab'),
        const SingleActivator(LogicalKeyboardKey.tab,
            control: true, shift: true): () => _onShortcut('prevTab'),
        const SingleActivator(LogicalKeyboardKey.equal, control: true): () =>
            _onShortcut('zoomIn'),
        const SingleActivator(LogicalKeyboardKey.minus, control: true): () =>
            _onShortcut('zoomOut'),
        const SingleActivator(LogicalKeyboardKey.digit0, control: true): () =>
            _onShortcut('zoomReset'),
        const SingleActivator(LogicalKeyboardKey.f11): () =>
            _onShortcut('fullscreen'),
        const SingleActivator(LogicalKeyboardKey.f12): () =>
            _onShortcut('inspector'),
        const SingleActivator(LogicalKeyboardKey.escape): () {
          if (_findVisible) {
            setState(() => _findVisible = false);
            final tab = _active;
            if (tab != null) unawaited(_engine.findStop(tab.id));
          }
        },
      },
      child: Focus(
        autofocus: true,
        child: Scaffold(
          body: Column(
            children: [
              if (!vertical) _tabStrip(compact: compact),
              _toolbar(compact: compact),
              if (_active?.loading == true)
                LinearProgressIndicator(
                  value: (_active!.progress > 0 && _active!.progress < 1)
                      ? _active!.progress
                      : null,
                  minHeight: 2,
                  color: _gold,
                  backgroundColor: Colors.transparent,
                ),
              if (_killSwitchBlocking)
                _banner(Icons.shield_outlined, s.t('killSwitchActive'),
                    color: Colors.redAccent),
              if (_tlsHost != null)
                _banner(
                  Icons.lock_open,
                  '${s.t('tlsError')} ($_tlsHost)',
                  color: Colors.orangeAccent,
                  actionLabel: s.t('tlsAllow'),
                  onAction: () {
                    unawaited(_engine.allowTlsForHost(_tlsTab));
                    setState(() => _tlsHost = null);
                  },
                  onDismiss: () => setState(() => _tlsHost = null),
                ),
              Expanded(
                child: Row(
                  children: [
                    if (vertical) _verticalTabs(),
                    Expanded(child: _webArea()),
                    if (_panel != Panel.none)
                      SizedBox(
                        width: compact ? size.width * 0.92 : 380,
                        child: _panelView(),
                      ),
                  ],
                ),
              ),
              if (_findVisible) _findBar(),
            ],
          ),
        ),
      ),
    );
  }

  Widget _banner(IconData icon, String text,
      {required Color color,
      String? actionLabel,
      VoidCallback? onAction,
      VoidCallback? onDismiss}) {
    return Material(
      color: color.withValues(alpha: 0.16),
      child: Row(children: [
        const SizedBox(width: 12),
        Icon(icon, size: 18, color: color),
        const SizedBox(width: 8),
        Expanded(child: Text(text, style: const TextStyle(fontSize: 13))),
        if (actionLabel != null)
          TextButton(onPressed: onAction, child: Text(actionLabel)),
        if (onDismiss != null)
          IconButton(
              icon: const Icon(Icons.close, size: 18),
              onPressed: onDismiss),
      ]),
    );
  }

  // ------------------------------------------------------------ tab UI ---

  Future<void> _tabContextMenu(BuildContext context, _Tab tab,
      Offset position) async {
    final overlay =
        Overlay.of(context).context.findRenderObject() as RenderBox;
    final choice = await showMenu<String>(
      context: context,
      position: RelativeRect.fromRect(
          position & const Size(1, 1), Offset.zero & overlay.size),
      items: [
        PopupMenuItem(value: 'new', child: Text(s.t('newTab'))),
        PopupMenuItem(value: 'dup', child: Text(s.t('duplicateTab'))),
        PopupMenuItem(value: 'reopen', child: Text(s.t('reopenTab'))),
        PopupMenuItem(value: 'close', child: Text(s.t('closeTab'))),
        PopupMenuItem(value: 'others', child: Text(s.t('closeOthers'))),
      ],
    );
    switch (choice) {
      case 'new':
        await _newTab();
      case 'dup':
        await _newTab(url: tab.url.isEmpty ? null : tab.url);
      case 'reopen':
        _onShortcut('reopenTab');
      case 'close':
        await _closeTab(tab.id);
      case 'others':
        for (final t in [..._tabs]) {
          if (t.id != tab.id) await _closeTab(t.id);
        }
    }
  }

  Widget _tabChip(_Tab tab, {required bool vertical}) {
    final active = tab.id == _activeId;
    return GestureDetector(
      onTap: () => _activate(tab.id),
      onSecondaryTapDown: (d) =>
          unawaited(_tabContextMenu(context, tab, d.globalPosition)),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOutCubic,
        constraints: vertical
            ? const BoxConstraints(minHeight: 40)
            : const BoxConstraints(minWidth: 120, maxWidth: 220),
        margin: vertical
            ? const EdgeInsets.symmetric(horizontal: 6, vertical: 2)
            : const EdgeInsetsDirectional.only(start: 4, top: 6),
        padding: const EdgeInsetsDirectional.only(start: 10, end: 4),
        decoration: BoxDecoration(
          color: active
              ? (_dark ? _navy2 : Colors.white)
              : (_dark
                  ? const Color(0xFF0A1E2E)
                  : const Color(0xFFCBDCE4)),
          borderRadius: vertical
              ? BorderRadius.circular(10)
              : const BorderRadius.vertical(top: Radius.circular(10)),
          border: active
              ? Border.all(color: _teal.withValues(alpha: 0.5))
              : null,
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          if (tab.loading)
            const SizedBox(
                width: 14,
                height: 14,
                child: CircularProgressIndicator(strokeWidth: 2))
          else
            Icon(tab.isHome ? Icons.home_outlined : Icons.public,
                size: 15, color: active ? _teal : null),
          const SizedBox(width: 7),
          Flexible(
            child: Text(tab.displayTitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                    fontSize: 13,
                    fontWeight:
                        active ? FontWeight.w600 : FontWeight.normal)),
          ),
          IconButton(
            icon: const Icon(Icons.close, size: 15),
            tooltip: s.t('closeTab'),
            visualDensity: VisualDensity.compact,
            onPressed: () => unawaited(_closeTab(tab.id)),
          ),
        ]),
      ),
    );
  }

  Widget _tabStrip({required bool compact}) {
    return Container(
      height: 44,
      color: _dark ? const Color(0xFF05121D) : const Color(0xFFDCE9EE),
      child: Row(children: [
        Expanded(
          child: ListView(
            scrollDirection: Axis.horizontal,
            children: [for (final t in _tabs) _tabChip(t, vertical: false)],
          ),
        ),
        IconButton(
          icon: const Icon(Icons.add),
          tooltip: '${s.t('newTab')} (Ctrl+T)',
          onPressed: () => unawaited(_newTab()),
        ),
      ]),
    );
  }

  Widget _verticalTabs() {
    return Container(
      width: 230,
      color: _dark ? const Color(0xFF05121D) : const Color(0xFFDCE9EE),
      child: Column(children: [
        Expanded(
          child: ListView(
            padding: const EdgeInsets.only(top: 8),
            children: [for (final t in _tabs) _tabChip(t, vertical: true)],
          ),
        ),
        ListTile(
          leading: const Icon(Icons.add),
          title: Text(s.t('newTab')),
          dense: true,
          onTap: () => unawaited(_newTab()),
        ),
      ]),
    );
  }

  // ------------------------------------------------------------- toolbar -

  Widget _toolbar({required bool compact}) {
    final tab = _active;
    final cs = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
      decoration: BoxDecoration(
        color: _dark ? _navy2 : const Color(0xFFF4F8FA),
        border: Border(
            bottom: BorderSide(color: cs.onSurface.withValues(alpha: 0.08))),
      ),
      child: Row(children: [
        IconButton(
          icon: const Icon(Icons.arrow_back),
          tooltip: s.t('back'),
          onPressed: (tab?.canBack == true)
              ? () => unawaited(_engine.goBack(tab!.id))
              : null,
        ),
        IconButton(
          icon: const Icon(Icons.arrow_forward),
          tooltip: s.t('forward'),
          onPressed: (tab?.canForward == true)
              ? () => unawaited(_engine.goForward(tab!.id))
              : null,
        ),
        IconButton(
          icon: Icon(tab?.loading == true ? Icons.close : Icons.refresh),
          tooltip: tab?.loading == true ? s.t('stop') : s.t('reload'),
          onPressed: tab == null || tab.isHome
              ? null
              : () => unawaited(tab.loading
                  ? _engine.stop(tab.id)
                  : _engine.reload(tab.id)),
        ),
        if (!compact)
          IconButton(
            icon: const Icon(Icons.home_outlined),
            tooltip: s.t('home'),
            onPressed: _goHome,
          ),
        const SizedBox(width: 4),
        Expanded(
          child: TextField(
            controller: _addressCtrl,
            focusNode: _addressFocus,
            textDirection: TextDirection.ltr,
            decoration: InputDecoration(
              hintText: s.t('addressHint'),
              prefixIcon: Icon(
                (tab?.url.startsWith('https://') ?? false)
                    ? Icons.lock_outline
                    : Icons.search,
                size: 18,
                color: _teal,
              ),
              filled: true,
              fillColor: cs.onSurface.withValues(alpha: 0.06),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(24),
                borderSide: BorderSide.none,
              ),
              contentPadding:
                  const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              isDense: true,
            ),
            style: const TextStyle(fontSize: 14),
            onSubmitted: _navigate,
            onTap: () => _addressCtrl.selection = TextSelection(
                baseOffset: 0, extentOffset: _addressCtrl.text.length),
          ),
        ),
        const SizedBox(width: 4),
        // Shield with live blocked count.
        Stack(children: [
          IconButton(
            icon: Icon(
                _shieldOn ? Icons.shield : Icons.shield_outlined,
                color: _shieldOn ? _teal : null),
            tooltip: s.t('shield'),
            onPressed: () => _togglePanel(Panel.shield),
          ),
          if ((tab?.blocked ?? 0) > 0)
            PositionedDirectional(
              end: 2,
              top: 2,
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                decoration: BoxDecoration(
                    color: _gold, borderRadius: BorderRadius.circular(8)),
                child: Text('${tab!.blocked}',
                    style: const TextStyle(
                        fontSize: 10,
                        color: Colors.black,
                        fontWeight: FontWeight.bold)),
              ),
            ),
        ]),
        IconButton(
          icon: Icon(_isBookmarked ? Icons.star : Icons.star_border,
              color: _isBookmarked ? _gold : null),
          tooltip: s.t('bookmark'),
          onPressed: tab == null || tab.isHome ? null : _toggleBookmark,
        ),
        if (!compact) ...[
          IconButton(
            icon: Icon(Icons.vpn_key_outlined,
                color: _xray.isRunning ? _teal : null),
            tooltip: s.t('vpn'),
            onPressed: () => _togglePanel(Panel.vpn),
          ),
          IconButton(
            icon: const Icon(Icons.mark_email_unread_outlined),
            tooltip: s.t('tempMail'),
            onPressed: () => _togglePanel(Panel.mail),
          ),
        ],
        if (tab != null && tab.zoom != 1.0)
          TextButton(
            onPressed: () => _setZoom(1.0),
            child: Text('${(tab.zoom * 100).round()}%'),
          ),
        _mainMenu(compact: compact),
      ]),
    );
  }

  void _togglePanel(Panel panel) {
    setState(() => _panel = _panel == panel ? Panel.none : panel);
    _syncBoundsSoon();
  }

  Widget _mainMenu({required bool compact}) {
    PopupMenuItem<String> item(String value, IconData icon, String label,
            [String? shortcut]) =>
        PopupMenuItem(
          value: value,
          child: Row(children: [
            Icon(icon, size: 18),
            const SizedBox(width: 10),
            Expanded(child: Text(label)),
            if (shortcut != null)
              Text(shortcut,
                  style: TextStyle(
                      fontSize: 11,
                      color: Theme.of(context)
                          .colorScheme
                          .onSurface
                          .withValues(alpha: 0.5))),
          ]),
        );
    return PopupMenuButton<String>(
      icon: const Icon(Icons.menu),
      tooltip: s.t('menu'),
      onOpened: () {
        _modalOpen++;
        _lastVisible = !_lastVisible;
        _syncBoundsSoon();
      },
      onCanceled: () {
        _modalOpen--;
        _lastVisible = !_lastVisible;
        _syncBoundsSoon();
      },
      onSelected: (value) {
        _modalOpen--;
        _lastVisible = !_lastVisible;
        _syncBoundsSoon();
        switch (value) {
          case 'newTab':
            unawaited(_newTab());
          case 'bookmarks':
            _togglePanel(Panel.bookmarks);
          case 'history':
            _togglePanel(Panel.history);
          case 'passwords':
            _togglePanel(Panel.passwords);
          case 'mail':
            _togglePanel(Panel.mail);
          case 'vpn':
            _togglePanel(Panel.vpn);
          case 'downloads':
            _togglePanel(Panel.downloads);
          case 'settings':
            _togglePanel(Panel.settings);
          case 'find':
            _onShortcut('find');
          case 'zoomIn':
            _onShortcut('zoomIn');
          case 'zoomOut':
            _onShortcut('zoomOut');
          case 'zoomReset':
            _onShortcut('zoomReset');
          case 'fullscreen':
            _onShortcut('fullscreen');
          case 'print':
            _onShortcut('print');
          case 'inspector':
            _onShortcut('inspector');
        }
      },
      itemBuilder: (context) => [
        item('newTab', Icons.add, s.t('newTab'), 'Ctrl+T'),
        const PopupMenuDivider(),
        item('bookmarks', Icons.star_border, s.t('bookmarks')),
        item('history', Icons.history, s.t('history'), 'Ctrl+H'),
        item('passwords', Icons.password_outlined, s.t('passwords')),
        item('mail', Icons.mark_email_unread_outlined, s.t('tempMail')),
        item('vpn', Icons.vpn_key_outlined, s.t('vpn')),
        item('downloads', Icons.download_outlined, s.t('downloads')),
        const PopupMenuDivider(),
        item('find', Icons.search, s.t('find'), 'Ctrl+F'),
        item('zoomIn', Icons.zoom_in, s.t('zoomIn'), 'Ctrl++'),
        item('zoomOut', Icons.zoom_out, s.t('zoomOut'), 'Ctrl+-'),
        item('zoomReset', Icons.zoom_out_map, s.t('zoomReset'), 'Ctrl+0'),
        item('fullscreen', Icons.fullscreen, s.t('fullscreen'), 'F11'),
        item('print', Icons.print_outlined, s.t('print'), 'Ctrl+P'),
        item('inspector', Icons.code, s.t('inspector'), 'F12'),
        const PopupMenuDivider(),
        item('settings', Icons.settings_outlined, s.t('settings')),
      ],
    );
  }

  // ------------------------------------------------------------- web area -

  Widget _webArea() {
    final tab = _active;
    return Container(
      key: _webAreaKey,
      color: _dark ? _navy : Colors.white,
      child: (tab == null || tab.isHome)
          ? _homePage()
          : const SizedBox.expand(), // native WebKit view sits here
    );
  }

  Widget _homePage() {
    final total = _settings.blockedTotal;
    Widget stat(String label, String value, IconData icon) => Container(
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.10),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: Colors.white.withValues(alpha: 0.18)),
          ),
          child: Column(children: [
            Icon(icon, color: _teal, size: 22),
            const SizedBox(height: 6),
            Text(value,
                style: const TextStyle(
                    color: Colors.white,
                    fontSize: 20,
                    fontWeight: FontWeight.bold)),
            Text(label,
                style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.75),
                    fontSize: 12)),
          ]),
        );
    final searchCtrl = TextEditingController();
    return Stack(fit: StackFit.expand, children: [
      Image.asset('assets/wallpaper_default.jpg', fit: BoxFit.cover),
      Container(color: _navy.withValues(alpha: 0.45)),
      Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Text('Netline',
                style: TextStyle(
                    color: Colors.white,
                    fontSize: 44,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 1)),
            const SizedBox(height: 18),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 620),
              child: TextField(
                controller: searchCtrl,
                autofocus: _loaded,
                decoration: InputDecoration(
                  hintText: s.t('searchHint'),
                  prefixIcon: const Icon(Icons.search, color: _teal),
                  filled: true,
                  fillColor: Colors.white.withValues(alpha: 0.92),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(28),
                    borderSide: BorderSide.none,
                  ),
                  contentPadding: const EdgeInsets.symmetric(
                      horizontal: 20, vertical: 16),
                ),
                onSubmitted: _navigate,
              ),
            ),
            const SizedBox(height: 22),
            Wrap(spacing: 12, runSpacing: 12, alignment: WrapAlignment.center,
                children: [
                  stat(s.t('statsBlocked'), '$total', Icons.shield),
                  stat(s.t('statsData'),
                      formatBytes(estimatedBytesSaved(total)),
                      Icons.data_saver_on_outlined),
                  stat(s.t('statsTime'),
                      formatDurationShort(estimatedTimeSaved(total)),
                      Icons.timer_outlined),
                ]),
            if (_bookmarks.isNotEmpty) ...[
              const SizedBox(height: 26),
              Text(s.t('quickLinks'),
                  style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.85),
                      fontWeight: FontWeight.w600)),
              const SizedBox(height: 10),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 760),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  alignment: WrapAlignment.center,
                  children: [
                    for (final b in _bookmarks.take(18))
                      ActionChip(
                        avatar: const Icon(Icons.public, size: 16),
                        label: Text(b.title.isEmpty
                            ? hostOfUrl(b.url)
                            : b.title),
                        onPressed: () => _navigate(b.url),
                      ),
                  ],
                ),
              ),
            ],
          ]),
        ),
      ),
    ]);
  }

  Widget _findBar() {
    final tab = _active;
    return Material(
      color: Theme.of(context).colorScheme.surface,
      child: Row(children: [
        const SizedBox(width: 12),
        Icon(Icons.search, size: 18, color: _teal),
        const SizedBox(width: 8),
        Expanded(
          child: TextField(
            controller: _findCtrl,
            autofocus: true,
            decoration: InputDecoration(
                hintText: s.t('findHint'), border: InputBorder.none),
            onChanged: (q) {
              if (tab != null && q.isNotEmpty) {
                unawaited(_engine.find(tab.id, q));
              }
            },
            onSubmitted: (q) {
              if (tab != null) unawaited(_engine.find(tab.id, q));
            },
          ),
        ),
        if (_findCount >= 0)
          Text('$_findCount ${s.t('matches')}',
              style: const TextStyle(fontSize: 12)),
        IconButton(
          icon: const Icon(Icons.keyboard_arrow_up),
          onPressed: tab == null
              ? null
              : () => unawaited(
                  _engine.find(tab.id, _findCtrl.text, forward: false)),
        ),
        IconButton(
          icon: const Icon(Icons.keyboard_arrow_down),
          onPressed: tab == null
              ? null
              : () => unawaited(_engine.find(tab.id, _findCtrl.text)),
        ),
        IconButton(
          icon: const Icon(Icons.close),
          onPressed: () {
            setState(() => _findVisible = false);
            if (tab != null) unawaited(_engine.findStop(tab.id));
          },
        ),
      ]),
    );
  }

  // --------------------------------------------------------------- panels -

  Widget _panelView() {
    final title = switch (_panel) {
      Panel.shield => s.t('shield'),
      Panel.bookmarks => s.t('bookmarks'),
      Panel.history => s.t('history'),
      Panel.passwords => s.t('passwords'),
      Panel.mail => s.t('tempMail'),
      Panel.vpn => s.t('vpn'),
      Panel.downloads => s.t('downloads'),
      Panel.settings => s.t('settings'),
      Panel.none => '',
    };
    return Container(
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surface,
        border: BorderDirectional(
            start: BorderSide(
                color: Theme.of(context)
                    .colorScheme
                    .onSurface
                    .withValues(alpha: 0.1))),
      ),
      child: Column(children: [
        Row(children: [
          const SizedBox(width: 16),
          Expanded(
              child: Text(title,
                  style: const TextStyle(
                      fontSize: 16, fontWeight: FontWeight.w700))),
          IconButton(
            icon: const Icon(Icons.close),
            onPressed: () => _togglePanel(_panel),
          ),
        ]),
        const Divider(height: 1),
        Expanded(
          child: switch (_panel) {
            Panel.shield => _shieldPanel(),
            Panel.bookmarks => _bookmarksPanel(),
            Panel.history => _historyPanel(),
            Panel.passwords => _passwordsPanel(),
            Panel.mail => _mailPanel(),
            Panel.vpn => _vpnPanel(),
            Panel.downloads => _downloadsPanel(),
            Panel.settings => _settingsPanel(),
            Panel.none => const SizedBox(),
          },
        ),
      ]),
    );
  }

  Widget _shieldPanel() {
    final tab = _active;
    return ListView(padding: const EdgeInsets.all(16), children: [
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        secondary: Icon(_shieldOn ? Icons.shield : Icons.shield_outlined,
            color: _shieldOn ? _teal : null, size: 30),
        title: Text(_shieldOn ? s.t('shieldOn') : s.t('shieldOff')),
        value: _shieldOn,
        onChanged: (v) async {
          setState(() => _shieldOn = v);
          await _engine.setShield(v, kBlockDomains);
          final t = _active;
          if (t != null && !t.isHome) await _engine.reload(t.id);
        },
      ),
      const SizedBox(height: 8),
      Text('${tab?.blocked ?? 0} ${s.t('blockedHere')}',
          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
      Text('${_settings.blockedTotal} ${s.t('blockedTotal')}'),
      const SizedBox(height: 16),
      Text(s.t('shieldNote'),
          style: TextStyle(
              fontSize: 12.5,
              color: Theme.of(context)
                  .colorScheme
                  .onSurface
                  .withValues(alpha: 0.7))),
      if (!_shieldFilterOk) ...[
        const SizedBox(height: 8),
        const Text(
            'Content filter failed to compile — policy blocking still active.',
            style: TextStyle(fontSize: 12.5, color: Colors.orangeAccent)),
      ],
      const SizedBox(height: 16),
      Text(
          '${s.t('engineInfo')}: WebKitGTK ${_versions['webkit'] ?? '?'} · '
          'GTK ${_versions['gtk'] ?? '?'}',
          style: const TextStyle(fontSize: 12.5)),
    ]);
  }

  Widget _bookmarksPanel() {
    if (_bookmarks.isEmpty) {
      return Center(child: Text(s.t('empty')));
    }
    return ListView.builder(
      itemCount: _bookmarks.length,
      itemBuilder: (context, i) {
        final b = _bookmarks[i];
        return ListTile(
          leading: const Icon(Icons.star, color: _gold, size: 20),
          title: Text(b.title.isEmpty ? b.url : b.title,
              maxLines: 1, overflow: TextOverflow.ellipsis),
          subtitle: Text(b.url,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textDirection: TextDirection.ltr),
          onTap: () => _navigate(b.url),
          trailing: PopupMenuButton<String>(
            onSelected: (v) async {
              if (v == 'openTab') await _newTab(url: b.url);
              if (v == 'copy') {
                await Clipboard.setData(ClipboardData(text: b.url));
                _snack(s.t('copied'));
              }
              if (v == 'edit') await _editBookmark(b);
              if (v == 'delete') {
                _bookmarks.remove(b);
                _saveSoon('bookmarks.json',
                    [for (final x in _bookmarks) x.toJson()],
                    immediate: true);
                setState(() {});
              }
            },
            itemBuilder: (context) => [
              PopupMenuItem(value: 'openTab', child: Text(s.t('newTab'))),
              PopupMenuItem(value: 'copy', child: Text(s.t('copy'))),
              PopupMenuItem(value: 'edit', child: Text(s.t('edit'))),
              PopupMenuItem(value: 'delete', child: Text(s.t('delete'))),
            ],
          ),
        );
      },
    );
  }

  Future<void> _editBookmark(Bookmark b) async {
    final titleCtrl = TextEditingController(text: b.title);
    final urlCtrl = TextEditingController(text: b.url);
    final ok = await _dialog<bool>((context) => AlertDialog(
          title: Text(s.t('edit')),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(
                controller: titleCtrl,
                decoration: InputDecoration(labelText: s.t('title'))),
            TextField(
                controller: urlCtrl,
                textDirection: TextDirection.ltr,
                decoration: InputDecoration(labelText: s.t('url'))),
          ]),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: Text(s.t('cancel'))),
            FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: Text(s.t('save'))),
          ],
        ));
    if (ok == true) {
      b.title = titleCtrl.text;
      b.url = urlCtrl.text;
      _saveSoon('bookmarks.json', [for (final x in _bookmarks) x.toJson()],
          immediate: true);
      setState(() {});
    }
  }

  Widget _historyPanel() {
    return Column(children: [
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: Row(children: [
          Expanded(child: Text('${_history.length}')),
          TextButton.icon(
            icon: const Icon(Icons.delete_sweep_outlined, size: 18),
            label: Text(s.t('clearHistory')),
            onPressed: () {
              _history = [];
              _saveSoon('history.json', const [], immediate: true);
              setState(() {});
            },
          ),
        ]),
      ),
      Expanded(
        child: _history.isEmpty
            ? Center(child: Text(s.t('empty')))
            : ListView.builder(
                itemCount: _history.length,
                itemBuilder: (context, i) {
                  final h = _history[i];
                  final when = DateTime.fromMillisecondsSinceEpoch(h.at);
                  return ListTile(
                    leading: const Icon(Icons.public, size: 20),
                    title: Text(h.title.isEmpty ? h.url : h.title,
                        maxLines: 1, overflow: TextOverflow.ellipsis),
                    subtitle: Text(
                        '${h.url}\n${when.toLocal()}'.split('.').first,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis),
                    isThreeLine: true,
                    onTap: () => _navigate(h.url),
                    trailing: IconButton(
                      icon: const Icon(Icons.close, size: 18),
                      tooltip: s.t('delete'),
                      onPressed: () {
                        _history.removeAt(i);
                        _saveSoon('history.json',
                            [for (final x in _history) x.toJson()],
                            immediate: true);
                        setState(() {});
                      },
                    ),
                  );
                },
              ),
      ),
    ]);
  }

  Widget _downloadsPanel() {
    if (_downloads.isEmpty) return Center(child: Text(s.t('empty')));
    return ListView.builder(
      itemCount: _downloads.length,
      itemBuilder: (context, i) {
        final d = _downloads[i];
        return ListTile(
          leading: Icon(
              d.state == 'finished'
                  ? Icons.download_done
                  : Icons.downloading,
              color: _teal),
          title: Text(d.filename,
              maxLines: 1, overflow: TextOverflow.ellipsis),
          subtitle: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(d.path,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textDirection: TextDirection.ltr),
                if (d.state != 'finished')
                  LinearProgressIndicator(value: d.progress),
              ]),
          trailing: PopupMenuButton<String>(
            onSelected: (v) {
              if (v == 'open') {
                unawaited(Process.run('xdg-open', [d.path]));
              }
              if (v == 'folder') {
                final dir = File(d.path).parent.path;
                unawaited(Process.run('xdg-open', [dir]));
              }
              if (v == 'copy') {
                unawaited(
                    Clipboard.setData(ClipboardData(text: d.path)));
              }
            },
            itemBuilder: (context) => [
              PopupMenuItem(value: 'open', child: Text(s.t('open'))),
              const PopupMenuItem(
                  value: 'folder', child: Text('Open folder')),
              PopupMenuItem(value: 'copy', child: Text(s.t('copy'))),
            ],
          ),
        );
      },
    );
  }

  Widget _settingsPanel() {
    return ListView(padding: const EdgeInsets.all(16), children: [
      Text(s.t('language'),
          style: const TextStyle(fontWeight: FontWeight.w700)),
      const SizedBox(height: 8),
      SegmentedButton<String>(
        segments: [
          ButtonSegment(value: 'auto', label: Text(s.t('auto'))),
          ButtonSegment(value: 'ar', label: Text(s.t('arabic'))),
          ButtonSegment(value: 'en', label: Text(s.t('english'))),
        ],
        selected: {_settings.language},
        onSelectionChanged: (v) {
          setState(() => _settings.language = v.first);
          _saveSettingsSoon();
          _syncBoundsSoon();
        },
      ),
      const SizedBox(height: 20),
      Text(s.t('theme'), style: const TextStyle(fontWeight: FontWeight.w700)),
      const SizedBox(height: 8),
      SegmentedButton<String>(
        segments: [
          ButtonSegment(
              value: 'dark',
              icon: const Icon(Icons.dark_mode_outlined),
              label: Text(s.t('dark'))),
          ButtonSegment(
              value: 'light',
              icon: const Icon(Icons.light_mode_outlined),
              label: Text(s.t('light'))),
        ],
        selected: {_settings.theme},
        onSelectionChanged: (v) {
          setState(() => _settings.theme = v.first);
          _saveSettingsSoon();
        },
      ),
      const SizedBox(height: 20),
      DropdownButtonFormField<String>(
        initialValue: _settings.searchEngine,
        decoration: InputDecoration(labelText: s.t('searchEngine')),
        items: [
          for (final e in kSearchEngines)
            DropdownMenuItem(value: e.id, child: Text(e.label)),
        ],
        onChanged: (v) {
          if (v == null) return;
          setState(() => _settings.searchEngine = v);
          _saveSettingsSoon();
        },
      ),
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: Text(s.t('verticalTabs')),
        value: _settings.verticalTabs,
        onChanged: (v) {
          setState(() => _settings.verticalTabs = v);
          _saveSettingsSoon();
          _syncBoundsSoon();
        },
      ),
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: Text(s.t('restoreSession')),
        value: _settings.restoreSession,
        onChanged: (v) {
          setState(() => _settings.restoreSession = v);
          _saveSettingsSoon();
        },
      ),
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: Text(s.t('shieldOn')),
        value: _settings.shieldDefault,
        onChanged: (v) {
          setState(() => _settings.shieldDefault = v);
          _saveSettingsSoon();
        },
      ),
      const Divider(height: 32),
      OutlinedButton.icon(
        icon: const Icon(Icons.cleaning_services_outlined),
        label: Text(s.t('clearData')),
        onPressed: () async {
          await _engine.clearBrowsingData();
          _history = [];
          _saveSoon('history.json', const [], immediate: true);
          _snack(s.t('cleared'));
          setState(() {});
        },
      ),
      const SizedBox(height: 24),
      Text(s.t('about'),
          style: const TextStyle(fontWeight: FontWeight.w700)),
      const SizedBox(height: 8),
      Text(s.t('aboutBody'), style: const TextStyle(fontSize: 13)),
      const SizedBox(height: 8),
      Text(
          '${s.t('engineInfo')}: WebKitGTK ${_versions['webkit'] ?? '?'} · '
          'GTK ${_versions['gtk'] ?? '?'} · Xray: '
          '${XrayManager.findBinary() ?? '—'}',
          style: const TextStyle(fontSize: 12.5)),
    ]);
  }

  // ------------------------------------------------------------ passwords -

  Widget _passwordsPanel() {
    if (!_vault.isUnlocked) {
      final masterCtrl = TextEditingController();
      return ListView(padding: const EdgeInsets.all(16), children: [
        const Icon(Icons.lock_outline, size: 40, color: _teal),
        const SizedBox(height: 12),
        Text(s.t('vaultNote'), style: const TextStyle(fontSize: 13)),
        const SizedBox(height: 16),
        TextField(
          controller: masterCtrl,
          obscureText: true,
          decoration: InputDecoration(labelText: s.t('masterPassword')),
          onSubmitted: (_) => _vaultOpen(masterCtrl.text),
        ),
        const SizedBox(height: 12),
        FilledButton(
          onPressed: () => _vaultOpen(masterCtrl.text),
          child: Text(_vaultExists ? s.t('unlock') : s.t('createVault')),
        ),
      ]);
    }
    final host = hostOfUrl(_active?.url ?? '');
    final matching = host.isEmpty ? <VaultEntry>[] : _vault.forHost(host);
    Widget entryTile(VaultEntry e) => ListTile(
          leading: const Icon(Icons.key_outlined, color: _gold),
          title: Text(e.site, maxLines: 1, overflow: TextOverflow.ellipsis),
          subtitle: Text(e.username,
              maxLines: 1, overflow: TextOverflow.ellipsis),
          trailing: Row(mainAxisSize: MainAxisSize.min, children: [
            TextButton(
              onPressed: () => _fillCredentials(e),
              child: Text(s.t('fill')),
            ),
            PopupMenuButton<String>(
              onSelected: (v) async {
                if (v == 'copyUser') {
                  await Clipboard.setData(ClipboardData(text: e.username));
                  _snack(s.t('copied'));
                }
                if (v == 'copyPass') {
                  await Clipboard.setData(ClipboardData(text: e.password));
                  _snack(s.t('copied'));
                }
                if (v == 'edit') await _editVaultEntry(e);
                if (v == 'delete') {
                  await _vault.remove(e.id);
                  setState(() {});
                }
              },
              itemBuilder: (context) => [
                PopupMenuItem(
                    value: 'copyUser',
                    child: Text('${s.t('copy')} ${s.t('username')}')),
                PopupMenuItem(
                    value: 'copyPass',
                    child: Text('${s.t('copy')} ${s.t('password')}')),
                PopupMenuItem(value: 'edit', child: Text(s.t('edit'))),
                PopupMenuItem(value: 'delete', child: Text(s.t('delete'))),
              ],
            ),
          ]),
        );
    return Column(children: [
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: Row(children: [
          Expanded(
              child: Text(s.t('fillNote'),
                  style: const TextStyle(fontSize: 12))),
          IconButton(
            icon: const Icon(Icons.lock_outline),
            tooltip: s.t('lock'),
            onPressed: () => setState(_vault.lock),
          ),
          IconButton(
            icon: const Icon(Icons.add),
            tooltip: s.t('add'),
            onPressed: () => _editVaultEntry(null),
          ),
        ]),
      ),
      Expanded(
        child: _vault.entries.isEmpty
            ? Center(child: Text(s.t('empty')))
            : ListView(children: [
                if (matching.isNotEmpty) ...[
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: Text(host,
                        style: const TextStyle(fontWeight: FontWeight.w700)),
                  ),
                  for (final e in matching) entryTile(e),
                  const Divider(),
                ],
                for (final e in _vault.entries)
                  if (!matching.contains(e)) entryTile(e),
              ]),
      ),
    ]);
  }

  Future<void> _vaultOpen(String master) async {
    if (master.isEmpty) return;
    try {
      if (_vaultExists) {
        await _vault.unlock(master);
      } else {
        await _vault.create(master);
        _vaultExists = true;
      }
      setState(() {});
    } on FormatException {
      _snack(s.t('wrongPassword'));
    }
  }

  Future<void> _fillCredentials(VaultEntry e) async {
    final tab = _active;
    if (tab == null || tab.isHome) {
      _snack(s.t('fillNote'));
      return;
    }
    final result = await _engine.evaluateJs(
        tab.id, autofillScript(e.username, e.password));
    _snack(result != null && result.isNotEmpty
        ? '✓ $result'
        : s.t('fillNote'));
  }

  Future<void> _editVaultEntry(VaultEntry? existing) async {
    final siteCtrl = TextEditingController(
        text: existing?.site ?? hostOfUrl(_active?.url ?? ''));
    final userCtrl = TextEditingController(text: existing?.username ?? '');
    final passCtrl = TextEditingController(text: existing?.password ?? '');
    var showPass = false;
    final ok = await _dialog<bool>((context) => StatefulBuilder(
          builder: (context, setLocal) => AlertDialog(
            title: Text(existing == null ? s.t('add') : s.t('edit')),
            content: Column(mainAxisSize: MainAxisSize.min, children: [
              TextField(
                  controller: siteCtrl,
                  textDirection: TextDirection.ltr,
                  decoration: InputDecoration(labelText: s.t('url'))),
              TextField(
                  controller: userCtrl,
                  decoration: InputDecoration(labelText: s.t('username'))),
              TextField(
                controller: passCtrl,
                obscureText: !showPass,
                decoration: InputDecoration(
                  labelText: s.t('password'),
                  suffixIcon: Row(mainAxisSize: MainAxisSize.min, children: [
                    IconButton(
                      icon: Icon(showPass
                          ? Icons.visibility_off
                          : Icons.visibility),
                      tooltip: showPass ? s.t('hide') : s.t('show'),
                      onPressed: () =>
                          setLocal(() => showPass = !showPass),
                    ),
                    IconButton(
                      icon: const Icon(Icons.casino_outlined),
                      tooltip: s.t('generate'),
                      onPressed: () => setLocal(
                          () => passCtrl.text = generatePassword()),
                    ),
                  ]),
                ),
              ),
            ]),
            actions: [
              TextButton(
                  onPressed: () => Navigator.pop(context, false),
                  child: Text(s.t('cancel'))),
              FilledButton(
                  onPressed: () => Navigator.pop(context, true),
                  child: Text(s.t('save'))),
            ],
          ),
        ));
    if (ok == true && siteCtrl.text.trim().isNotEmpty) {
      await _vault.upsert(VaultEntry(
        id: existing?.id ?? newVaultId(),
        site: siteCtrl.text.trim(),
        username: userCtrl.text,
        password: passCtrl.text,
      ));
      setState(() {});
    }
  }

  // ----------------------------------------------------------------- mail -

  Widget _mailPanel() {
    if (!_mail.isConfigured || _mailEditingProvider) {
      return _mailSetupPanel();
    }
    final box = _mail.box;
    return Column(children: [
      Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(s.t('mailNote'), style: const TextStyle(fontSize: 12.5)),
              const SizedBox(height: 12),
              if (box == null)
                FilledButton.icon(
                  icon: const Icon(Icons.add),
                  label: Text(s.t('mailCreate')),
                  onPressed: _mailBusy ? null : _mailCreate,
                )
              else ...[
                Row(children: [
                  Expanded(
                    child: SelectableText(box.address,
                        textDirection: TextDirection.ltr,
                        style: const TextStyle(
                            fontWeight: FontWeight.w700, fontSize: 14)),
                  ),
                  IconButton(
                    icon: const Icon(Icons.copy, size: 18),
                    tooltip: s.t('copy'),
                    onPressed: () async {
                      await Clipboard.setData(
                          ClipboardData(text: box.address));
                      _snack(s.t('copied'));
                    },
                  ),
                  IconButton(
                    icon: const Icon(Icons.refresh, size: 18),
                    tooltip: s.t('mailRefresh'),
                    onPressed: _mailBusy ? null : _mailRefresh,
                  ),
                  IconButton(
                    icon: const Icon(Icons.delete_outline, size: 18),
                    tooltip: s.t('mailDelete'),
                    onPressed: _mailBusy ? null : _mailDelete,
                  ),
                ]),
              ],
              if (_mailBusy) const LinearProgressIndicator(minHeight: 2),
              Row(children: [
                const Icon(Icons.verified_user_outlined,
                    size: 16, color: _teal),
                const SizedBox(width: 6),
                Expanded(
                    child: Text(s.t('mailConfigured'),
                        style: const TextStyle(fontSize: 12))),
                TextButton(
                  onPressed: () =>
                      setState(() => _mailEditingProvider = true),
                  child: Text(s.t('mailEditProvider')),
                ),
              ]),
            ]),
      ),
      const Divider(height: 1),
      Expanded(
        child: _mailMessages.isEmpty
            ? Center(child: Text(s.t('empty')))
            : ListView.builder(
                itemCount: _mailMessages.length,
                itemBuilder: (context, i) {
                  final m = _mailMessages[i];
                  return ListTile(
                    leading: const Icon(Icons.mail_outline, color: _teal),
                    title: Text(m.subject.isEmpty ? '(no subject)' : m.subject,
                        maxLines: 1, overflow: TextOverflow.ellipsis),
                    subtitle: Text('${m.from}\n${m.intro}',
                        maxLines: 2, overflow: TextOverflow.ellipsis),
                    isThreeLine: true,
                    onTap: () => _mailOpen(m),
                  );
                },
              ),
      ),
    ]);
  }

  Widget _mailSetupPanel() {
    final cfg = _mail.config ?? MailProviderConfig();
    final baseCtrl = TextEditingController(text: cfg.baseUrl);
    final tokenCtrl = TextEditingController(text: cfg.apiToken);
    final emailCtrl = TextEditingController(text: cfg.accountEmail);
    final passCtrl = TextEditingController(text: cfg.accountPassword);
    Widget field(TextEditingController c, String label,
            {bool obscure = false, String? hint}) =>
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: TextField(
            controller: c,
            obscureText: obscure,
            textDirection: TextDirection.ltr,
            decoration:
                InputDecoration(labelText: label, hintText: hint),
          ),
        );
    return ListView(padding: const EdgeInsets.all(16), children: [
      const Icon(Icons.mark_email_unread_outlined, size: 36, color: _gold),
      const SizedBox(height: 10),
      Text(s.t('mailSetupTitle'),
          style: const TextStyle(
              fontSize: 15, fontWeight: FontWeight.w700)),
      const SizedBox(height: 10),
      Text(s.t('mailSetupGuide'), style: const TextStyle(fontSize: 13)),
      const SizedBox(height: 18),
      field(baseCtrl, s.t('mailBaseUrl'), hint: 'https://api.example.com'),
      field(tokenCtrl, s.t('mailApiToken'), obscure: true),
      field(emailCtrl, s.t('mailAccountEmail')),
      field(passCtrl, s.t('mailAccountPassword'), obscure: true),
      FilledButton(
        onPressed: () async {
          final config = MailProviderConfig(
            baseUrl: baseCtrl.text.trim(),
            apiToken: tokenCtrl.text.trim(),
            accountEmail: emailCtrl.text.trim(),
            accountPassword: passCtrl.text,
          );
          if (!config.isConfigured) {
            _snack(s.t('mailSetupTitle'));
            return;
          }
          await _mailConfigStore.save(config);
          _mail.config = config;
          setState(() => _mailEditingProvider = false);
          unawaited(_restoreMail());
        },
        child: Text(s.t('mailSaveProvider')),
      ),
      if (_mail.isConfigured) ...[
        const SizedBox(height: 10),
        OutlinedButton(
          onPressed: () async {
            await _mail.deleteMailbox();
            await _mailConfigStore.clear();
            _mail.config = null;
            _mailMessages = [];
            setState(() => _mailEditingProvider = false);
          },
          child: Text(s.t('mailRemoveProvider')),
        ),
        TextButton(
          onPressed: () => setState(() => _mailEditingProvider = false),
          child: Text(s.t('cancel')),
        ),
      ],
    ]);
  }

  Future<void> _mailCreate() async {
    setState(() => _mailBusy = true);
    try {
      await _mail.create();
      _mailMessages = await _mail.messages();
    } catch (e) {
      _snack('mail: $e');
    }
    if (mounted) setState(() => _mailBusy = false);
  }

  Future<void> _mailRefresh() async {
    setState(() => _mailBusy = true);
    try {
      _mailMessages = await _mail.messages();
    } catch (e) {
      _snack('mail: $e');
    }
    if (mounted) setState(() => _mailBusy = false);
  }

  Future<void> _mailDelete() async {
    setState(() => _mailBusy = true);
    await _mail.deleteMailbox();
    _mailMessages = [];
    if (mounted) setState(() => _mailBusy = false);
  }

  Future<void> _mailOpen(MailMessage summary) async {
    setState(() => _mailBusy = true);
    MailMessage full;
    try {
      full = await _mail.message(summary.id);
    } catch (e) {
      _snack('mail: $e');
      if (mounted) setState(() => _mailBusy = false);
      return;
    }
    if (mounted) setState(() => _mailBusy = false);
    final codes = full.otpCodes;
    await _dialog<void>((context) => AlertDialog(
          title: Text(full.subject.isEmpty ? '(no subject)' : full.subject),
          content: SizedBox(
            width: 560,
            child: SingleChildScrollView(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(full.from,
                        style: const TextStyle(fontWeight: FontWeight.w600)),
                    const SizedBox(height: 8),
                    if (codes.isNotEmpty) ...[
                      Wrap(spacing: 8, children: [
                        for (final code in codes)
                          ActionChip(
                            avatar: const Icon(Icons.pin_outlined, size: 16),
                            label: Text('${s.t('otp')}: $code'),
                            onPressed: () async {
                              await Clipboard.setData(
                                  ClipboardData(text: code));
                              _snack(s.t('copied'));
                            },
                          ),
                      ]),
                      const SizedBox(height: 12),
                    ],
                    SelectableText(full.text.isNotEmpty
                        ? full.text
                        : full.intro),
                  ]),
            ),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(context),
                child: Text(s.t('cancel'))),
          ],
        ));
  }

  // ------------------------------------------------------------------ VPN -

  Widget _vpnPanel() {
    final binary = XrayManager.findBinary();
    return ListView(padding: const EdgeInsets.all(16), children: [
      Row(children: [
        Icon(Icons.vpn_key,
            color: _xray.isRunning ? _teal : null, size: 28),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            _xray.isRunning
                ? '${s.t('vpnConnected')}\n${_xray.activeServer?.displayName ?? ''}'
                : s.t('vpnOff'),
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
        ),
      ]),
      const SizedBox(height: 8),
      Text(s.t('vpnNote'), style: const TextStyle(fontSize: 12.5)),
      if (binary == null) ...[
        const SizedBox(height: 8),
        Text(s.t('xrayMissing'),
            style:
                const TextStyle(fontSize: 12.5, color: Colors.orangeAccent)),
      ],
      const SizedBox(height: 14),
      FilledButton.icon(
        icon: const Icon(Icons.content_paste),
        label: Text(s.t('vpnImport')),
        onPressed: _vpnImport,
      ),
      const SizedBox(height: 12),
      for (final server in _vpnStore.servers)
        Card(
          child: ListTile(
            leading: Icon(
              _vpnStore.selectedId == server.id
                  ? Icons.radio_button_checked
                  : Icons.radio_button_unchecked,
              color: _vpnStore.selectedId == server.id ? _teal : null,
            ),
            title: Text(server.displayName,
                maxLines: 1, overflow: TextOverflow.ellipsis),
            subtitle: Text(
                '${server.protocol.label} · ${server.address}:${server.port}'
                ' · ${server.network}/${server.security}'
                '${_pings[server.id] != null ? ' · ${_pings[server.id]} ms' : ''}',
                textDirection: TextDirection.ltr),
            onTap: () {
              setState(() => _vpnStore.selectedId = server.id);
              unawaited(_vpnStore.save());
            },
            trailing: PopupMenuButton<String>(
              onSelected: (v) async {
                if (v == 'connect') await _vpnConnect(server);
                if (v == 'ping') {
                  final ms = await XrayManager.pingMs(server);
                  setState(() => _pings[server.id] = ms);
                  _snack(ms == null
                      ? '${server.displayName}: —'
                      : '${server.displayName}: $ms ms');
                }
                if (v == 'edit') await _vpnEdit(server);
                if (v == 'delete') {
                  _vpnStore.servers.remove(server);
                  await _vpnStore.save();
                  setState(() {});
                }
              },
              itemBuilder: (context) => [
                PopupMenuItem(
                    value: 'connect', child: Text(s.t('vpnConnect'))),
                PopupMenuItem(value: 'ping', child: Text(s.t('ping'))),
                PopupMenuItem(value: 'edit', child: Text(s.t('edit'))),
                PopupMenuItem(value: 'delete', child: Text(s.t('delete'))),
              ],
            ),
          ),
        ),
      if (_vpnStore.servers.isEmpty)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Text(s.t('empty')),
        ),
      const SizedBox(height: 8),
      Row(children: [
        Expanded(
          child: FilledButton(
            onPressed: (_xray.isRunning ||
                    _vpnStore.servers.isEmpty ||
                    binary == null)
                ? null
                : () {
                    final server = _vpnStore.servers.firstWhere(
                        (x) => x.id == _vpnStore.selectedId,
                        orElse: () => _vpnStore.servers.first);
                    unawaited(_vpnConnect(server));
                  },
            child: Text(s.t('vpnConnect')),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: OutlinedButton(
            onPressed: _vpnDesired ? () => unawaited(_vpnDisconnect()) : null,
            child: Text(s.t('vpnDisconnect')),
          ),
        ),
      ]),
      const SizedBox(height: 16),
      DropdownButtonFormField<String>(
        initialValue: _settings.dnsId,
        decoration: InputDecoration(labelText: s.t('dns')),
        items: [
          for (final d in kDnsChoices.where((d) => d.id != 'custom'))
            DropdownMenuItem(value: d.id, child: Text(d.label)),
        ],
        onChanged: (v) {
          if (v == null) return;
          setState(() => _settings.dnsId = v);
          _saveSettingsSoon();
        },
      ),
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: Text(s.t('killSwitch')),
        subtitle: Text(s.t('killSwitchNote'),
            style: const TextStyle(fontSize: 12)),
        value: _settings.killSwitch,
        onChanged: (v) {
          setState(() => _settings.killSwitch = v);
          _saveSettingsSoon();
          unawaited(_applyVpnRouting());
        },
      ),
      if (_xray.logs.isNotEmpty)
        ExpansionTile(
          title: Text(s.t('logs')),
          children: [
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              color: Colors.black.withValues(alpha: 0.25),
              child: SelectableText(
                _xray.logs.reversed.take(40).toList().reversed.join('\n'),
                textDirection: TextDirection.ltr,
                style: const TextStyle(fontFamily: 'monospace', fontSize: 11),
              ),
            ),
          ],
        ),
    ]);
  }

  Future<void> _vpnImport() async {
    final ctrl = TextEditingController();
    final ok = await _dialog<bool>((context) => AlertDialog(
          title: Text(s.t('vpnImport')),
          content: TextField(
            controller: ctrl,
            maxLines: 5,
            textDirection: TextDirection.ltr,
            decoration: InputDecoration(
                hintText: s.t('vpnImportHint'),
                border: const OutlineInputBorder()),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: Text(s.t('cancel'))),
            FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: Text(s.t('add'))),
          ],
        ));
    if (ok != true || ctrl.text.trim().isEmpty) return;
    try {
      final parsed = parseShareLinks(ctrl.text);
      if (parsed.isEmpty) throw const FormatException('no links');
      _vpnStore.servers.addAll(parsed);
      _vpnStore.selectedId = parsed.first.id;
      await _vpnStore.save();
      setState(() {});
    } on FormatException catch (e) {
      // Never echo the pasted link back (it contains credentials).
      _snack('Import: ${e.message}');
    }
  }

  Future<void> _vpnEdit(VpnServer server) async {
    final name = TextEditingController(text: server.name);
    final address = TextEditingController(text: server.address);
    final port = TextEditingController(text: '${server.port}');
    final credential = TextEditingController(text: server.credential);
    final sni = TextEditingController(text: server.sni);
    final host = TextEditingController(text: server.host);
    final path = TextEditingController(text: server.path);
    var network = server.network;
    var security = server.security;
    Widget field(TextEditingController c, String label,
            {bool obscure = false}) =>
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: TextField(
            controller: c,
            obscureText: obscure,
            textDirection: TextDirection.ltr,
            decoration: InputDecoration(labelText: label),
          ),
        );
    final ok = await _dialog<bool>((context) => StatefulBuilder(
          builder: (context, setLocal) => AlertDialog(
            title: Text('${s.t('edit')} · ${server.protocol.label}'),
            content: SizedBox(
              width: 440,
              child: SingleChildScrollView(
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  field(name, s.t('name')),
                  field(address, s.t('address')),
                  field(port, s.t('port')),
                  field(credential, s.t('credential'), obscure: true),
                  Row(children: [
                    Expanded(
                      child: DropdownButtonFormField<String>(
                        initialValue: network,
                        decoration:
                            InputDecoration(labelText: s.t('network')),
                        items: const [
                          DropdownMenuItem(value: 'tcp', child: Text('tcp')),
                          DropdownMenuItem(value: 'ws', child: Text('ws')),
                          DropdownMenuItem(
                              value: 'grpc', child: Text('grpc')),
                        ],
                        onChanged: (v) =>
                            setLocal(() => network = v ?? network),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: DropdownButtonFormField<String>(
                        initialValue: security,
                        decoration:
                            InputDecoration(labelText: s.t('security')),
                        items: const [
                          DropdownMenuItem(
                              value: 'none', child: Text('none')),
                          DropdownMenuItem(value: 'tls', child: Text('tls')),
                          DropdownMenuItem(
                              value: 'reality', child: Text('reality')),
                        ],
                        onChanged: (v) =>
                            setLocal(() => security = v ?? security),
                      ),
                    ),
                  ]),
                  const SizedBox(height: 10),
                  field(sni, 'SNI'),
                  field(host, s.t('hostHeader')),
                  field(path, s.t('path')),
                ]),
              ),
            ),
            actions: [
              TextButton(
                  onPressed: () => Navigator.pop(context, false),
                  child: Text(s.t('cancel'))),
              FilledButton(
                  onPressed: () => Navigator.pop(context, true),
                  child: Text(s.t('save'))),
            ],
          ),
        ));
    if (ok == true) {
      server
        ..name = name.text
        ..address = address.text.trim()
        ..port = int.tryParse(port.text) ?? server.port
        ..credential = credential.text
        ..sni = sni.text.trim()
        ..host = host.text.trim()
        ..path = path.text
        ..network = network
        ..security = security;
      await _vpnStore.save();
      setState(() {});
    }
  }
}
