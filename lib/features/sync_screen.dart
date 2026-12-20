/// End-to-end encrypted backup/sync + send-tab (v1.1).
///
/// Honest model: Netline has NO account and NO sync server. The encrypted
/// package (PBKDF2 + AES-GCM) travels as a file or through the user's own
/// WebDAV storage. Passwords, API keys and the WebDAV password are never
/// included in the package.
///
/// Send/receive tab: the tab {url,title} is encrypted under a pairing code
/// (v11_logic encodeTabPayload) and uploaded to a fixed WebDAV inbox file —
/// the file never contains a plaintext URL. Copy/paste of the same payload
/// is the no-WebDAV fallback.
///
/// Auto-sync is partial by design and labelled as such: "sync on open"
/// checks the WebDAV backup's stamp when this screen opens and tells you
/// if a newer one exists; uploading/restoring still needs your passphrase
/// and a tap. There is no background sync.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';

import '../state.dart';
import 'common.dart';
import 'logic.dart';
import 'v11_logic.dart';

const _fileName = 'netline-backup.json';
const _tabInboxName = 'netline-tab-inbox.txt';

/// Feature settings allowed in a snapshot / accepted on restore.
/// Anything else in a package is ignored, so a crafted package cannot
/// overwrite encrypted secrets (ai_key_*, webdav_pass, …) with plaintext.
const _syncableFeatureKeys = {
  'rss_feeds',
  'containers',
  'userscripts',
  'playlist',
  'ai_provider',
  'ai_model',
  'webdav_url',
  'webdav_user',
  'sync_auto_on_open',
};

class SyncScreen extends StatefulWidget {
  const SyncScreen({super.key, required this.state});
  final BrowserState state;
  @override
  State<SyncScreen> createState() => _SyncScreenState();
}

class _SyncScreenState extends State<SyncScreen> {
  BrowserState get state => widget.state;
  bool get _ar => state.lang == 'ar';
  String _t(String en, String ar) => _ar ? ar : en;

  final _passCtrl = TextEditingController();
  final _davUrlCtrl = TextEditingController();
  final _davUserCtrl = TextEditingController();
  final _davPassCtrl = TextEditingController();
  final _pairCtrl = TextEditingController();
  final _payloadCtrl = TextEditingController();
  bool _busy = false;
  bool _autoOnOpen = false;
  String? _status;
  TabPayload? _receivedTab;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    for (final c in [
      _passCtrl,
      _davUrlCtrl,
      _davUserCtrl,
      _davPassCtrl,
      _pairCtrl,
      _payloadCtrl,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    _davUrlCtrl.text = await storeGet(state, 'webdav_url') ?? '';
    _davUserCtrl.text = await storeGet(state, 'webdav_user') ?? '';
    _davPassCtrl.text = await storeGetSecret(state, 'webdav_pass') ?? '';
    _pairCtrl.text = await storeGetSecret(state, 'sync_pairing_code') ?? '';
    _autoOnOpen = (await storeGet(state, 'sync_auto_on_open')) == '1';
    if (mounted) setState(() {});
    if (_autoOnOpen) await _checkRemoteOnOpen();
  }

  Future<void> _saveDav() async {
    await storeSet(state, 'webdav_url', _davUrlCtrl.text.trim());
    await storeSet(state, 'webdav_user', _davUserCtrl.text.trim());
    await storeSetSecret(state, 'webdav_pass', _davPassCtrl.text);
  }

  bool _passOk() {
    if (_passCtrl.text.length < 8) {
      setState(() => _status = tr(state, 'sync_pass_short'));
      return false;
    }
    return true;
  }

  bool _davOk() {
    if (_davUrlCtrl.text.trim().isEmpty) {
      setState(() => _status = tr(state, 'sync_webdav_url'));
      return false;
    }
    return true;
  }

  void _setBusy(bool v, [String? status]) {
    if (!mounted) return;
    setState(() {
      _busy = v;
      if (status != null) _status = status;
    });
  }

  // ------------------------------------------------------------ snapshot ---
  /// Snapshot of syncable data (no secrets, ever). v1.1 non-secret
  /// settings ride in an optional `v11Settings` object; old snapshots
  /// without it still restore, and old app versions ignore it.
  Future<String> _snapshotJson() async {
    List<dynamic> jsonOf(List<dynamic> items) => items.map((i) {
      try {
        return (i as dynamic).toJson();
      } catch (_) {
        return {'title': i.title.toString(), 'url': i.url.toString()};
      }
    }).toList();
    final features = <String, String?>{};
    for (final k in _syncableFeatureKeys) {
      features[k] = await storeGet(state, k);
    }
    return jsonEncode({
      'v': 1,
      'exportedAt': DateTime.now().toIso8601String(),
      'bookmarks': jsonOf(state.bookmarks),
      'history': jsonOf(state.history),
      'pinned': jsonOf(state.pinned),
      'features': features,
      'v11Settings': {
        'dataSaverMode': state.dataSaverMode,
        'textScale': state.textScale,
        'textReflow': state.textReflow,
        'autoplayDefault': state.autoplayDefault,
        'verticalTabs': state.verticalTabs,
        'gesturesEnabled': state.gesturesEnabled,
        'tabSleepMinutes': state.tabSleepMinutes,
        'sessionRestoreEnabled': state.sessionRestoreEnabled,
      },
    });
  }

  Future<String> _encryptedPackage() async =>
      encryptSyncPackage(await _snapshotJson(), _passCtrl.text);

  Future<void> _restorePackage(String envelope) async {
    final plain = decryptSyncPackage(envelope, _passCtrl.text);
    final data = jsonDecode(plain) as Map<String, dynamic>;
    // Feature settings restore directly (whitelisted plain settings only).
    final features = (data['features'] as Map?) ?? {};
    for (final e in features.entries) {
      final key = e.key.toString();
      if (e.value is String && _syncableFeatureKeys.contains(key)) {
        await storeSet(state, key, e.value as String);
      }
    }
    // v1.1 settings (absent in old snapshots -> keep current values).
    final v11 = data['v11Settings'];
    if (v11 is Map) {
      try {
        if (v11['dataSaverMode'] is String) {
          await state.setDataSaverMode(v11['dataSaverMode'] as String);
        }
        if (v11['textScale'] is num) {
          await state.setTextScale((v11['textScale'] as num).toDouble());
        }
        if (v11['textReflow'] is bool) {
          await state.setTextReflow(v11['textReflow'] as bool);
        }
        if (v11['autoplayDefault'] is bool) {
          await state.setAutoplayDefault(v11['autoplayDefault'] as bool);
        }
        if (v11['verticalTabs'] is bool) {
          await state.setVerticalTabs(v11['verticalTabs'] as bool);
        }
        if (v11['gesturesEnabled'] is bool) {
          await state.setGesturesEnabled(v11['gesturesEnabled'] as bool);
        }
        if (v11['tabSleepMinutes'] is num) {
          await state.setTabSleepMinutes(
            (v11['tabSleepMinutes'] as num).toInt(),
          );
        }
        if (v11['sessionRestoreEnabled'] is bool) {
          await state.setSessionRestoreEnabled(
            v11['sessionRestoreEnabled'] as bool,
          );
        }
      } catch (_) {
        /* settings restore is best-effort */
      }
    }
    List<Map<String, dynamic>> maps(String key) => ((data[key] as List?) ?? [])
        .whereType<Map>()
        .map((m) => m.map((k, v) => MapEntry(k.toString(), v)))
        .toList();
    try {
      final contRaw = features['containers'];
      if (contRaw is String && contRaw.isNotEmpty) {
        final decoded = jsonDecode(contRaw);
        if (decoded is List) {
          state.containers
            ..clear()
            ..addAll(
              decoded.whereType<Map>().map(
                (m) => ContainerInfo.fromJson(
                  m.map((k, v) => MapEntry(k.toString(), v)),
                ),
              ),
            );
        }
      }
    } catch (_) {
      /* containers restore is best-effort */
    }
    try {
      state.bookmarks
        ..clear()
        ..addAll(maps('bookmarks').map(Bookmark.fromJson));
      state.history
        ..clear()
        ..addAll(maps('history').map(HistoryEntry.fromJson));
      state.pinned
        ..clear()
        ..addAll(maps('pinned').map(PinnedSite.fromJson));
    } catch (_) {
      await storeSet(state, 'sync_pending_restore', plain);
    }
    try {
      await state.saveAll();
    } catch (_) {
      /* B persists on next save */
    }
    // Reflect restored WebDAV/auto settings in this screen.
    await _load();
  }

  // -------------------------------------------------------------- file -----
  Future<void> _exportFile() async {
    if (!_passOk()) return;
    _setBusy(true, '');
    try {
      final pkg = await _encryptedPackage();
      final tmp = File('${Directory.systemTemp.path}/$_fileName');
      await tmp.writeAsString(pkg);
      final saved = await engineSaveToDownloads(state, tmp.path, _fileName);
      _setBusy(
        false,
        '${tr(state, 'sync_exported')}${saved != null ? ': $saved' : ''}',
      );
      state.toast(tr(state, 'sync_exported'));
    } catch (e) {
      _setBusy(false, '${tr(state, 'failed')}: $e');
    }
  }

  Future<void> _importFile() async {
    if (!_passOk()) return;
    _setBusy(true, '');
    try {
      final path = await enginePickFile(state, '*/*');
      if (path == null) {
        _setBusy(false);
        return;
      }
      final envelope = await File(path).readAsString();
      await _restorePackage(envelope);
      _setBusy(false, tr(state, 'sync_imported'));
      state.toast(tr(state, 'sync_imported'));
    } on FormatException {
      _setBusy(false, tr(state, 'sync_wrong_pass'));
    } catch (e) {
      _setBusy(false, '${tr(state, 'failed')}: $e');
    }
  }

  // ------------------------------------------------------------ WebDAV -----
  String _davFileUrl(String name) {
    var base = _davUrlCtrl.text.trim();
    if (!base.endsWith('/')) base = '$base/';
    return '$base$name';
  }

  Map<String, String> get _davHeaders => {
    'Authorization':
        'Basic ${base64Encode(utf8.encode('${_davUserCtrl.text.trim()}:${_davPassCtrl.text}'))}',
  };

  /// PROPFIND (Depth: 0) on [url]; returns the response or null on error.
  Future<HttpResult?> _propfind(String url) async {
    try {
      return await httpJson(
        'PROPFIND',
        url,
        headers: {..._davHeaders, 'Depth': '0'},
        maxRetries: 0,
      );
    } catch (_) {
      return null;
    }
  }

  String? _stampOf(HttpResult res) {
    final etag = RegExp(
      r'<[^>]*getetag[^>]*>([^<]+)<',
      caseSensitive: false,
    ).firstMatch(res.body)?.group(1)?.trim();
    final modified = RegExp(
      r'<[^>]*getlastmodified[^>]*>([^<]+)<',
      caseSensitive: false,
    ).firstMatch(res.body)?.group(1)?.trim();
    final stamp = [etag, modified].whereType<String>().join('|');
    return stamp.isEmpty ? null : stamp;
  }

  Future<void> _rememberRemoteStamp() async {
    final res = await _propfind(_davFileUrl(_fileName));
    final stamp = res == null ? null : _stampOf(res);
    if (stamp != null) await storeSet(state, 'sync_remote_stamp', stamp);
  }

  /// "Sync on open" check: compare the remote backup stamp with the last
  /// one this device uploaded/restored. Never downloads or decrypts here —
  /// that needs the passphrase and an explicit tap.
  Future<void> _checkRemoteOnOpen() async {
    if (_davUrlCtrl.text.trim().isEmpty) return;
    final res = await _propfind(_davFileUrl(_fileName));
    if (res == null || res.status == 404) return;
    if (res.status != 207 && res.status != 200) return;
    final stamp = _stampOf(res);
    if (stamp == null) return;
    final known = await storeGet(state, 'sync_remote_stamp');
    if (known != stamp && mounted) {
      setState(
        () => _status = _t(
          'A backup on your WebDAV looks newer than the last one this device synced. Enter your passphrase and tap "Download & restore" to apply it.',
          'تبدو نسخة على WebDAV الخاص بك أحدث من آخر نسخة زامنها هذا الجهاز. أدخل عبارة السر واضغط «تنزيل واستعادة» لتطبيقها.',
        ),
      );
    }
  }

  Future<void> _testDav() async {
    if (!_davOk()) return;
    _setBusy(true, '');
    try {
      await _saveDav();
      var res = await _propfind(_davUrlCtrl.text.trim());
      if (res != null && res.status == 405) {
        // Some servers refuse PROPFIND on the folder; try OPTIONS.
        res = await httpJson(
          'OPTIONS',
          _davUrlCtrl.text.trim(),
          headers: _davHeaders,
          maxRetries: 0,
        );
      }
      if (res == null) {
        _setBusy(
          false,
          _t(
            'Could not reach the WebDAV server. Check the URL and your connection.',
            'تعذّر الوصول لسيرفر WebDAV. تحقق من الرابط واتصالك.',
          ),
        );
      } else if (res.status == 207 || res.status == 200) {
        _setBusy(
          false,
          _t(
            'WebDAV connection works. You can upload/download below.',
            'اتصال WebDAV يعمل. يمكنك الرفع/التنزيل بالأسفل.',
          ),
        );
      } else if (res.status == 401 || res.status == 403) {
        _setBusy(
          false,
          _t(
            'WebDAV rejected the username/password (HTTP ${res.status}). Use an app password if your provider offers one.',
            'رفض WebDAV اسم المستخدم/كلمة المرور (HTTP ${res.status}). استخدم كلمة مرور تطبيق إن وفّرها مزوّدك.',
          ),
        );
      } else if (res.status == 404) {
        _setBusy(
          false,
          _t(
            'Folder not found (HTTP 404). Check the WebDAV URL — it must point to an existing folder.',
            'المجلد غير موجود (HTTP 404). تحقق من رابط WebDAV — يجب أن يشير لمجلد موجود.',
          ),
        );
      } else {
        _setBusy(false, '${tr(state, 'failed')}: HTTP ${res.status}');
      }
    } catch (e) {
      _setBusy(false, '${tr(state, 'failed')}: $e');
    }
  }

  Future<void> _davUpload() async {
    if (!_passOk() || !_davOk()) return;
    _setBusy(true, '');
    try {
      await _saveDav();
      final res = await httpPutText(
        _davFileUrl(_fileName),
        await _encryptedPackage(),
        headers: _davHeaders,
      );
      if (res.status >= 200 && res.status < 300) {
        await _rememberRemoteStamp();
        _setBusy(false, tr(state, 'sync_exported'));
        state.toast(tr(state, 'sync_exported'));
      } else {
        _setBusy(false, '${tr(state, 'failed')}: HTTP ${res.status}');
      }
    } catch (e) {
      _setBusy(false, '${tr(state, 'failed')}: $e');
    }
  }

  Future<void> _davDownload() async {
    if (!_passOk() || !_davOk()) return;
    _setBusy(true, '');
    try {
      await _saveDav();
      final res = await httpText(_davFileUrl(_fileName), headers: _davHeaders);
      if (res.status != 200) {
        _setBusy(false, '${tr(state, 'failed')}: HTTP ${res.status}');
        return;
      }
      await _restorePackage(res.body);
      await _rememberRemoteStamp();
      _setBusy(false, tr(state, 'sync_imported'));
      state.toast(tr(state, 'sync_imported'));
    } on FormatException {
      _setBusy(false, tr(state, 'sync_wrong_pass'));
    } catch (e) {
      _setBusy(false, '${tr(state, 'failed')}: $e');
    }
  }

  // --------------------------------------------------------- send tab ------
  bool _pairOk() {
    if (_pairCtrl.text.trim().length < 4) {
      setState(
        () => _status = _t(
          'Set a pairing code of at least 4 characters — the same code on both devices. It encrypts the tab; anyone with the code and the payload can open it, so keep it private.',
          'عيّن رمز اقتران من 4 أحرف على الأقل — الرمز نفسه على الجهازين. هو يشفّر التبويب؛ ومن يملك الرمز والحمولة يستطيع فتحه، فحافظ على سرّيته.',
        ),
      );
      return false;
    }
    return true;
  }

  Future<void> _savePairing() =>
      storeSetSecret(state, 'sync_pairing_code', _pairCtrl.text.trim());

  String? _currentTabPayload() {
    final tab = state.active;
    if (tab.url.trim().isEmpty || tab.url == 'about:blank') {
      setState(
        () => _status = _t(
          'Open a page first — the current tab is empty.',
          'افتح صفحة أولًا — التبويب الحالي فارغ.',
        ),
      );
      return null;
    }
    return encodeTabPayload(
      url: tab.url,
      title: tab.title,
      pairingCode: _pairCtrl.text.trim(),
    );
  }

  Future<void> _sendTabWebDav() async {
    if (!_pairOk() || !_davOk()) return;
    final payload = _currentTabPayload();
    if (payload == null) return;
    _setBusy(true, '');
    try {
      await _saveDav();
      await _savePairing();
      // Only the encrypted payload is uploaded — never the plaintext URL.
      final res = await httpPutText(
        _davFileUrl(_tabInboxName),
        payload,
        headers: _davHeaders,
      );
      if (res.status >= 200 && res.status < 300) {
        _payloadCtrl.text = payload;
        _setBusy(
          false,
          _t(
            'Encrypted tab sent to your WebDAV inbox ($_tabInboxName). On the other device, open this screen and tap "Receive tab".',
            'أُرسل التبويب المشفّر لصندوق WebDAV الخاص بك ($_tabInboxName). على الجهاز الآخر، افتح هذه الشاشة واضغط «استلام تبويب».',
          ),
        );
      } else {
        _setBusy(false, '${tr(state, 'failed')}: HTTP ${res.status}');
      }
    } catch (e) {
      _setBusy(false, '${tr(state, 'failed')}: $e');
    }
  }

  Future<void> _makePayloadForCopy() async {
    if (!_pairOk()) return;
    final payload = _currentTabPayload();
    if (payload == null) return;
    await _savePairing();
    setState(() {
      _payloadCtrl.text = payload;
      _status = _t(
        'Encrypted payload ready below — copy it and paste it on the other device. It contains no readable URL.',
        'الحمولة المشفّرة جاهزة بالأسفل — انسخها والصقها على الجهاز الآخر. لا تحتوي رابطًا مقروءًا.',
      );
    });
  }

  void _decodePayload(String payload) {
    try {
      final tab = decodeTabPayload(payload, _pairCtrl.text.trim());
      setState(() {
        _receivedTab = tab;
        _status = _t(
          'Tab received and decrypted. Tap "Open received tab" to open it.',
          'استُلم التبويب وفُكّ تشفيره. اضغط «فتح التبويب المستلم» لفتحه.',
        );
      });
    } on FormatException {
      setState(() {
        _receivedTab = null;
        _status = _t(
          'Could not decrypt: wrong pairing code or corrupted payload.',
          'تعذّر فك التشفير: رمز اقتران خاطئ أو حمولة تالفة.',
        );
      });
    }
  }

  Future<void> _receiveTabWebDav() async {
    if (!_pairOk() || !_davOk()) return;
    _setBusy(true, '');
    try {
      await _saveDav();
      await _savePairing();
      final res = await httpText(
        _davFileUrl(_tabInboxName),
        headers: _davHeaders,
      );
      if (res.status == 404) {
        _setBusy(
          false,
          _t(
            'No tab in your WebDAV inbox yet. Send one from the other device first.',
            'لا تبويب في صندوق WebDAV بعد. أرسل واحدًا من الجهاز الآخر أولًا.',
          ),
        );
        return;
      }
      if (res.status != 200) {
        _setBusy(false, '${tr(state, 'failed')}: HTTP ${res.status}');
        return;
      }
      _payloadCtrl.text = res.body.trim();
      _setBusy(false);
      _decodePayload(res.body);
    } catch (e) {
      _setBusy(false, '${tr(state, 'failed')}: $e');
    }
  }

  void _openReceivedTab() {
    final tab = _receivedTab;
    if (tab == null) return;
    final uri = Uri.tryParse(tab.url);
    if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) {
      setState(
        () => _status = _t(
          'Received tab is not an http(s) address, so it was not opened: ${tab.url}',
          'التبويب المستلم ليس عنوان http(s)، لذا لم يُفتح: ${tab.url}',
        ),
      );
      return;
    }
    state.openTab(tab.url);
    state.toast(_t('Opening received tab', 'جارٍ فتح التبويب المستلم'));
  }

  // ------------------------------------------------------------------ UI ---
  Widget _guideCard() => FeatureCard(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          _t('How sync works here', 'كيف تعمل المزامنة هنا'),
          style: const TextStyle(fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 8),
        Text(
          _t(
            'Netline has no account and no sync server. Your backup is encrypted on this device with your passphrase, and only the encrypted file travels — through a file you move yourself, or through WebDAV storage that you own.\n\n'
                'WebDAV is a standard way apps read/write files on a server you choose. Examples you can use: a Nextcloud or ownCloud account (yours or hosted), Koofr, or your own server. Provider terms, quotas and whether WebDAV is included vary — check yours.\n\n'
                'Setup: 1) In your provider, find its WebDAV URL for a folder (Nextcloud example: https://your-server/remote.php/dav/files/you/).  2) Create an app password there if offered, instead of your main password.  3) Paste URL, username and password below.  4) Tap "Test connection", then upload here and download on the other device with the same passphrase.',
            'لا يوجد لدى Netline حساب ولا سيرفر مزامنة. تُشفّر نسختك على هذا الجهاز بعبارة سرك، ولا يسافر إلا الملف المشفّر — عبر ملف تنقله بنفسك، أو عبر تخزين WebDAV تملكه.\n\n'
                'WebDAV طريقة قياسية تقرأ بها التطبيقات الملفات وتكتبها على سيرفر تختاره. أمثلة يمكنك استخدامها: حساب Nextcloud أو ownCloud (خاص بك أو مستضاف)، أو Koofr، أو سيرفرك الخاص. تختلف شروط المزوّدين وحصصهم وما إذا كان WebDAV مشمولًا — تحقق من مزوّدك.\n\n'
                'الإعداد: 1) في مزوّدك، اعثر على رابط WebDAV لمجلد (مثال Nextcloud: https://your-server/remote.php/dav/files/you/).  2) أنشئ كلمة مرور تطبيق هناك إن توفرت، بدل كلمتك الرئيسية.  3) الصق الرابط واسم المستخدم وكلمة المرور بالأسفل.  4) اضغط «اختبار الاتصال»، ثم ارفع هنا ونزّل على الجهاز الآخر بعبارة السر نفسها.',
          ),
          style: const TextStyle(height: 1.5),
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    return FeatureScaffold(
      state: state,
      titleKey: 'sync_title',
      child: ListView(
        physics: listPhysics,
        padding: const EdgeInsets.all(16),
        children: [
          FeatureCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  tr(state, 'sync_note'),
                  style: const TextStyle(height: 1.5),
                ),
                const SizedBox(height: 8),
                Text(
                  tr(state, 'sync_includes'),
                  style: const TextStyle(height: 1.5, fontSize: 13),
                ),
                const SizedBox(height: 8),
                Text(
                  _t(
                    'Also included: v1.1 settings (data saver, text scale/reflow, autoplay, vertical tabs, gestures, tab sleep, session restore). Never included: passwords, API keys, WebDAV password, pairing code.',
                    'يشمل أيضًا: إعدادات v1.1 (توفير البيانات، حجم النص/إعادة التدفق، التشغيل التلقائي، التبويبات العمودية، الإيماءات، نوم التبويبات، استعادة الجلسة). لا يشمل أبدًا: كلمات المرور، مفاتيح API، كلمة مرور WebDAV، رمز الاقتران.',
                  ),
                  style: const TextStyle(height: 1.5, fontSize: 13),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          _guideCard(),
          const SizedBox(height: 16),
          TextField(
            controller: _passCtrl,
            obscureText: true,
            decoration: InputDecoration(
              labelText: tr(state, 'sync_passphrase'),
              border: const OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              FeatureButton(
                label: tr(state, 'sync_export'),
                icon: Icons.upload_file,
                onPressed: _busy ? null : _exportFile,
              ),
              FeatureButton(
                label: tr(state, 'sync_import'),
                icon: Icons.file_download_outlined,
                filled: false,
                onPressed: _busy ? null : _importFile,
              ),
            ],
          ),
          const SizedBox(height: 24),
          Text(
            tr(state, 'sync_webdav'),
            style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _davUrlCtrl,
            keyboardType: TextInputType.url,
            decoration: InputDecoration(
              labelText: tr(state, 'sync_webdav_url'),
              hintText: 'https://example.com/remote.php/dav/files/you/',
              border: const OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _davUserCtrl,
            decoration: InputDecoration(
              labelText: tr(state, 'sync_webdav_user'),
              border: const OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _davPassCtrl,
            obscureText: true,
            decoration: InputDecoration(
              labelText: tr(state, 'sync_webdav_pass'),
              border: const OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              FeatureButton(
                label: _t('Save WebDAV settings', 'حفظ إعدادات WebDAV'),
                icon: Icons.save_outlined,
                filled: false,
                onPressed: _busy
                    ? null
                    : () async {
                        await _saveDav();
                        state.toast(tr(state, 'ai_key_saved'));
                      },
              ),
              FeatureButton(
                label: _t('Test connection', 'اختبار الاتصال'),
                icon: Icons.network_check,
                filled: false,
                onPressed: _busy ? null : _testDav,
              ),
              FeatureButton(
                label: tr(state, 'sync_upload'),
                icon: Icons.cloud_upload_outlined,
                onPressed: _busy ? null : _davUpload,
              ),
              FeatureButton(
                label: tr(state, 'sync_download'),
                icon: Icons.cloud_download_outlined,
                filled: false,
                onPressed: _busy ? null : _davDownload,
              ),
            ],
          ),
          const SizedBox(height: 16),
          FeatureCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        _t(
                          'Check for newer backup when this screen opens',
                          'التحقق من نسخة أحدث عند فتح هذه الشاشة',
                        ),
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                    ),
                    Switch(
                      value: _autoOnOpen,
                      onChanged: (v) async {
                        setState(() => _autoOnOpen = v);
                        await storeSet(
                          state,
                          'sync_auto_on_open',
                          v ? '1' : '0',
                        );
                        if (v) await _checkRemoteOnOpen();
                      },
                    ),
                  ],
                ),
                Text(
                  _t(
                    'Partial: this only checks on open and tells you if a newer encrypted backup exists. Uploading and restoring are manual (your passphrase + a tap). There is no background sync.',
                    'جزئي: يتحقق هذا عند الفتح فقط ويخبرك إن وُجدت نسخة مشفّرة أحدث. الرفع والاستعادة يدويان (عبارة سرك + ضغطة). لا توجد مزامنة في الخلفية.',
                  ),
                  style: const TextStyle(height: 1.5, fontSize: 13),
                ),
              ],
            ),
          ),
          const SizedBox(height: 24),
          Text(
            _t('Send / receive a tab', 'إرسال / استلام تبويب'),
            style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 8),
          Text(
            _t(
              'The current tab is encrypted with your pairing code before it leaves this device. The WebDAV inbox file ($_tabInboxName) and the copy/paste payload never contain a readable URL. Use the same pairing code on both devices.',
              'يُشفّر التبويب الحالي برمز اقترانك قبل مغادرة هذا الجهاز. ملف صندوق WebDAV ‏($_tabInboxName) وحمولة النسخ/اللصق لا يحتويان أبدًا رابطًا مقروءًا. استخدم رمز الاقتران نفسه على الجهازين.',
            ),
            style: const TextStyle(height: 1.5, fontSize: 13),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _pairCtrl,
            obscureText: true,
            decoration: InputDecoration(
              labelText: _t(
                'Pairing code (same on both devices)',
                'رمز الاقتران (نفسه على الجهازين)',
              ),
              border: const OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              FeatureButton(
                label: _t(
                  'Send current tab via WebDAV',
                  'إرسال التبويب الحالي عبر WebDAV',
                ),
                icon: Icons.send_to_mobile_outlined,
                onPressed: _busy ? null : _sendTabWebDav,
              ),
              FeatureButton(
                label: _t('Receive tab from WebDAV', 'استلام تبويب من WebDAV'),
                icon: Icons.mobile_screen_share_outlined,
                filled: false,
                onPressed: _busy ? null : _receiveTabWebDav,
              ),
              FeatureButton(
                label: _t('Make copy/paste payload', 'إنشاء حمولة نسخ/لصق'),
                icon: Icons.content_copy_outlined,
                filled: false,
                onPressed: _busy ? null : _makePayloadForCopy,
              ),
            ],
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _payloadCtrl,
            minLines: 2,
            maxLines: 5,
            decoration: InputDecoration(
              labelText: _t(
                'Encrypted tab payload (paste here to receive)',
                'حمولة التبويب المشفّرة (الصق هنا للاستلام)',
              ),
              border: const OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              FeatureButton(
                label: tr(state, 'copy'),
                icon: Icons.copy,
                filled: false,
                onPressed: () {
                  if (_payloadCtrl.text.trim().isEmpty) {
                    setState(
                      () => _status = _t(
                        'Nothing to copy yet — send a tab or make a payload first.',
                        'لا شيء لنسخه بعد — أرسل تبويبًا أو أنشئ حمولة أولًا.',
                      ),
                    );
                    return;
                  }
                  copyText(state, _payloadCtrl.text.trim());
                },
              ),
              FeatureButton(
                label: _t('Decrypt pasted payload', 'فك تشفير الحمولة الملصقة'),
                icon: Icons.lock_open_outlined,
                filled: false,
                onPressed: _busy
                    ? null
                    : () {
                        if (!_pairOk()) return;
                        if (_payloadCtrl.text.trim().isEmpty) {
                          setState(
                            () => _status = _t(
                              'Paste an encrypted payload first.',
                              'الصق حمولة مشفّرة أولًا.',
                            ),
                          );
                          return;
                        }
                        _savePairing();
                        _decodePayload(_payloadCtrl.text);
                      },
              ),
            ],
          ),
          if (_receivedTab != null) ...[
            const SizedBox(height: 12),
            FeatureCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _receivedTab!.title.isEmpty
                        ? _receivedTab!.url
                        : _receivedTab!.title,
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 4),
                  SelectableText(
                    _receivedTab!.url,
                    style: const TextStyle(fontSize: 13),
                  ),
                  const SizedBox(height: 8),
                  FeatureButton(
                    label: _t('Open received tab', 'فتح التبويب المستلم'),
                    icon: Icons.open_in_new,
                    onPressed: _openReceivedTab,
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 16),
          if (_busy) const Center(child: CircularProgressIndicator()),
          if (_status != null && _status!.isNotEmpty)
            FeatureCard(
              child: Text(_status!, style: const TextStyle(height: 1.5)),
            ),
        ],
      ),
    );
  }
}
