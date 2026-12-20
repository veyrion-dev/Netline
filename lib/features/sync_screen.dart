/// End-to-end encrypted backup/sync. The package (PBKDF2 + AES-GCM) travels
/// as a file or via the user's own WebDAV. Netline runs no sync server.
/// Passwords and API keys are never included in the package.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';

import '../state.dart';
import 'common.dart';
import 'logic.dart';

const _fileName = 'netline-backup.json';

class SyncScreen extends StatefulWidget {
  const SyncScreen({super.key, required this.state});
  final BrowserState state;
  @override
  State<SyncScreen> createState() => _SyncScreenState();
}

class _SyncScreenState extends State<SyncScreen> {
  BrowserState get state => widget.state;
  final _passCtrl = TextEditingController();
  final _davUrlCtrl = TextEditingController();
  final _davUserCtrl = TextEditingController();
  final _davPassCtrl = TextEditingController();
  bool _busy = false;
  String? _status;

  @override
  void initState() {
    super.initState();
    _loadDav();
  }

  @override
  void dispose() {
    for (final c in [_passCtrl, _davUrlCtrl, _davUserCtrl, _davPassCtrl]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _loadDav() async {
    _davUrlCtrl.text = await storeGet(state, 'webdav_url') ?? '';
    _davUserCtrl.text = await storeGet(state, 'webdav_user') ?? '';
    _davPassCtrl.text = await storeGetSecret(state, 'webdav_pass') ?? '';
    if (mounted) setState(() {});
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

  /// Snapshot of syncable data (no secrets, ever).
  Future<String> _snapshotJson() async {
    List<dynamic> jsonOf(List<dynamic> items) => items.map((i) {
          try {
            return (i as dynamic).toJson();
          } catch (_) {
            return {'title': i.title.toString(), 'url': i.url.toString()};
          }
        }).toList();
    final featureKeys = [
      'rss_feeds', 'containers', 'userscripts', 'playlist',
      'ai_provider', 'ai_model', 'webdav_url', 'webdav_user',
    ];
    final features = <String, String?>{};
    for (final k in featureKeys) {
      features[k] = await storeGet(state, k);
    }
    return jsonEncode({
      'v': 1,
      'exportedAt': DateTime.now().toIso8601String(),
      'bookmarks': jsonOf(state.bookmarks),
      'history': jsonOf(state.history),
      'pinned': jsonOf(state.pinned),
      'features': features,
    });
  }

  Future<String> _encryptedPackage() async =>
      encryptSyncPackage(await _snapshotJson(), _passCtrl.text);

  Future<void> _restorePackage(String envelope) async {
    final plain = decryptSyncPackage(envelope, _passCtrl.text);
    final data = jsonDecode(plain) as Map<String, dynamic>;
    // Feature settings restore directly (plain settings only).
    final features = (data['features'] as Map?) ?? {};
    for (final e in features.entries) {
      if (e.value is String) {
        await storeSet(state, e.key.toString(), e.value as String);
      }
    }
    // Bookmarks/history/pinned: rebuild via fromJson (SPEC contract) into
    // the live BrowserState lists, then persist through saveAll().
    List<Map<String, dynamic>> maps(String key) =>
        ((data[key] as List?) ?? [])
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
            ..addAll(decoded
                .whereType<Map>()
                .map((m) => ContainerInfo.fromJson(
                    m.map((k, v) => MapEntry(k.toString(), v)))));
        }
      }
    } catch (_) {/* containers restore is best-effort */}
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
      // If B's lists are unmodifiable, keep the package for its loader.
      await storeSet(state, 'sync_pending_restore', plain);
    }
    try {
      await state.saveAll();
    } catch (_) {/* B persists on next save */}
  }

  Future<void> _exportFile() async {
    if (!_passOk()) return;
    setState(() {
      _busy = true;
      _status = null;
    });
    try {
      final pkg = await _encryptedPackage();
      final tmp = File(
          '${Directory.systemTemp.path}/$_fileName');
      await tmp.writeAsString(pkg);
      final saved =
          await engineSaveToDownloads(state, tmp.path, _fileName);
      setState(() => _status =
          '${tr(state, 'sync_exported')}${saved != null ? ': $saved' : ''}');
      state.toast(tr(state, 'sync_exported'));
    } catch (e) {
      setState(() => _status = '${tr(state, 'failed')}: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _importFile() async {
    if (!_passOk()) return;
    setState(() {
      _busy = true;
      _status = null;
    });
    try {
      final path = await enginePickFile(state, '*/*');
      if (path == null) return;
      final envelope = await File(path).readAsString();
      await _restorePackage(envelope);
      setState(() => _status = tr(state, 'sync_imported'));
      state.toast(tr(state, 'sync_imported'));
    } on FormatException {
      setState(() => _status = tr(state, 'sync_wrong_pass'));
    } catch (e) {
      setState(() => _status = '${tr(state, 'failed')}: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String get _davFileUrl {
    var base = _davUrlCtrl.text.trim();
    if (!base.endsWith('/')) base = '$base/';
    return '$base$_fileName';
  }

  Map<String, String> get _davHeaders => {
        'Authorization':
            'Basic ${base64Encode(utf8.encode('${_davUserCtrl.text.trim()}:${_davPassCtrl.text}'))}',
      };

  Future<void> _davUpload() async {
    if (!_passOk()) return;
    if (_davUrlCtrl.text.trim().isEmpty) {
      setState(() => _status = tr(state, 'sync_webdav_url'));
      return;
    }
    setState(() {
      _busy = true;
      _status = null;
    });
    try {
      await _saveDav();
      final res = await httpPutText(_davFileUrl, await _encryptedPackage(),
          headers: _davHeaders);
      if (res.status >= 200 && res.status < 300) {
        setState(() => _status = tr(state, 'sync_exported'));
        state.toast(tr(state, 'sync_exported'));
      } else {
        setState(() => _status = '${tr(state, 'failed')}: HTTP ${res.status}');
      }
    } catch (e) {
      setState(() => _status = '${tr(state, 'failed')}: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _davDownload() async {
    if (!_passOk()) return;
    if (_davUrlCtrl.text.trim().isEmpty) {
      setState(() => _status = tr(state, 'sync_webdav_url'));
      return;
    }
    setState(() {
      _busy = true;
      _status = null;
    });
    try {
      await _saveDav();
      final res = await httpText(_davFileUrl, headers: _davHeaders);
      if (res.status != 200) {
        setState(() => _status = '${tr(state, 'failed')}: HTTP ${res.status}');
        return;
      }
      await _restorePackage(res.body);
      setState(() => _status = tr(state, 'sync_imported'));
      state.toast(tr(state, 'sync_imported'));
    } on FormatException {
      setState(() => _status = tr(state, 'sync_wrong_pass'));
    } catch (e) {
      setState(() => _status = '${tr(state, 'failed')}: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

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
                Text(tr(state, 'sync_note'),
                    style: const TextStyle(height: 1.5)),
                const SizedBox(height: 8),
                Text(tr(state, 'sync_includes'),
                    style: const TextStyle(height: 1.5, fontSize: 13)),
              ],
            ),
          ),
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
          Wrap(spacing: 8, runSpacing: 8, children: [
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
          ]),
          const SizedBox(height: 24),
          Text(tr(state, 'sync_webdav'),
              style:
                  const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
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
          Wrap(spacing: 8, runSpacing: 8, children: [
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
          ]),
          const SizedBox(height: 16),
          if (_busy) const Center(child: CircularProgressIndicator()),
          if (_status != null) FeatureCard(child: Text(_status!)),
        ],
      ),
    );
  }
}
