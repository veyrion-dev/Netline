/// Live downloads list driven by engine events:
/// downloadStarted / downloadProgress / downloadDone / downloadError,
/// with pause / resume / cancel / open / delete.
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';

import '../state.dart';
import 'common.dart';
import 'logic.dart';

const _downloadsKey = 'downloads_history';

class DownloadsScreen extends StatefulWidget {
  const DownloadsScreen({super.key, required this.state});
  final BrowserState state;
  @override
  State<DownloadsScreen> createState() => _DownloadsScreenState();
}

class _DownloadsScreenState extends State<DownloadsScreen> {
  BrowserState get state => widget.state;
  List<Map<String, dynamic>> _items = [];
  StreamSubscription<Map<dynamic, dynamic>>? _sub;

  @override
  void initState() {
    super.initState();
    _load();
    _sub = engineEvents(state).listen(_onEvent);
    state.addListener(_onStateChanged);
  }

  void _onStateChanged() {
    _mergeStateDownloads();
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    state.removeListener(_onStateChanged);
    _sub?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    _items = await storeGetJsonList(state, _downloadsKey);
    _mergeStateDownloads();
    if (mounted) setState(() {});
  }

  /// BrowserState also tracks downloads (agent B); merge so nothing is lost
  /// whichever screen was open when the event arrived.
  void _mergeStateDownloads() {
    for (final d in state.downloads) {
      final id = d['id']?.toString();
      if (id == null) continue;
      final existing = _byId(id);
      if (existing == null) {
        _items = [
          {
            'id': id,
            'url': d['url']?.toString() ?? '',
            'filename': d['filename']?.toString() ?? 'download',
            'total': (d['total'] as num?)?.toInt() ?? 0,
            'downloaded': (d['downloaded'] as num?)?.toInt() ?? 0,
            'speedBps': (d['speedBps'] as num?)?.toInt() ?? 0,
            'status': d['status']?.toString() ?? 'active',
            'path': d['path']?.toString(),
          },
          ..._items,
        ];
      } else {
        existing['downloaded'] =
            (d['downloaded'] as num?)?.toInt() ?? existing['downloaded'];
        existing['total'] =
            (d['total'] as num?)?.toInt() ?? existing['total'];
        existing['speedBps'] =
            (d['speedBps'] as num?)?.toInt() ?? existing['speedBps'];
        if (d['status'] != null) existing['status'] = d['status'];
        if (d['path'] != null) existing['path'] = d['path'];
      }
    }
  }

  Future<void> _persist() =>
      storeSetJsonList(state, _downloadsKey, _items.take(100).toList());

  Map<String, dynamic>? _byId(String? id) {
    for (final i in _items) {
      if (i['id']?.toString() == id) return i;
    }
    return null;
  }

  void _onEvent(Map<dynamic, dynamic> e) {
    final id = e['id']?.toString();
    switch (e['type']) {
      case 'downloadStarted':
        if (_byId(id) == null) {
          _items = [
            {
              'id': id,
              'url': e['url']?.toString() ?? '',
              'filename': e['filename']?.toString() ?? 'download',
              'total': (e['total'] as num?)?.toInt() ?? 0,
              'downloaded': 0,
              'speedBps': 0,
              'status': 'active',
              'path': null,
            },
            ..._items,
          ];
        }
        break;
      case 'downloadProgress':
        final item = _byId(id);
        if (item != null) {
          item['downloaded'] = (e['downloaded'] as num?)?.toInt() ?? 0;
          item['total'] = (e['total'] as num?)?.toInt() ?? item['total'];
          item['speedBps'] = (e['speedBps'] as num?)?.toInt() ?? 0;
          if (item['status'] != 'paused') item['status'] = 'active';
        }
        break;
      case 'downloadDone':
        final item = _byId(id);
        if (item != null) {
          item['status'] = 'done';
          item['path'] = e['path']?.toString();
          item['downloaded'] = item['total'];
        }
        break;
      case 'downloadError':
        final item = _byId(id);
        if (item != null) {
          item['status'] = 'failed';
          item['error'] = e['message']?.toString();
        }
        break;
      default:
        return;
    }
    _persist();
    if (mounted) setState(() {});
  }

  Future<void> _control(Map<String, dynamic> item, String action) async {
    final id = item['id'].toString();
    try {
      await engineCall(state, action, [id], {#id: id});
      setState(() {
        item['status'] = switch (action) {
          'pauseDownload' => 'paused',
          'resumeDownload' => 'active',
          'cancelDownload' => 'cancelled',
          _ => item['status'],
        };
      });
      await _persist();
    } catch (_) {
      state.toast(tr(state, 'failed'));
    }
  }

  String _statusLabel(Map<String, dynamic> item) =>
      switch (item['status']?.toString()) {
        'done' => tr(state, 'dl_done'),
        'failed' || 'error' => tr(state, 'dl_failed'),
        'paused' => tr(state, 'dl_paused'),
        'cancelled' => tr(state, 'dl_cancelled'),
        _ => tr(state, 'dl_active'),
      };

  @override
  Widget build(BuildContext context) {
    return FeatureScaffold(
      state: state,
      titleKey: 'dl_title',
      child: _items.isEmpty
          ? emptyNote(state, 'dl_empty')
          : ListView(
              physics: listPhysics,
              padding: const EdgeInsets.all(16),
              children: [
                for (var i = 0; i < _items.length; i++) ...[
                  _tile(_items[i], i),
                  const SizedBox(height: 8),
                ],
              ],
            ),
    );
  }

  Widget _tile(Map<String, dynamic> item, int index) {
    final total = (item['total'] as num?)?.toInt() ?? 0;
    final downloaded = (item['downloaded'] as num?)?.toInt() ?? 0;
    final speed = (item['speedBps'] as num?)?.toInt() ?? 0;
    final status = item['status']?.toString() ?? 'active';
    final progress =
        total > 0 ? (downloaded / total).clamp(0.0, 1.0) : null;
    return FeatureCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(item['filename'].toString(),
              style: const TextStyle(fontWeight: FontWeight.w700),
              maxLines: 2,
              overflow: TextOverflow.ellipsis),
          const SizedBox(height: 2),
          Text(
            [
              _statusLabel(item),
              if (total > 0)
                '${formatBytes(downloaded)} / ${formatBytes(total)}',
              if ((status == 'active' || status == 'downloading') && speed > 0) '${formatBytes(speed)}/s',
              if (item['error'] != null) item['error'].toString(),
            ].join(' • '),
            style: const TextStyle(fontSize: 13),
          ),
          if (status == 'active' || status == 'downloading' || status == 'paused') ...[
            const SizedBox(height: 8),
            LinearProgressIndicator(value: progress),
          ],
          Wrap(spacing: 4, children: [
            if (status == 'active' || status == 'downloading')
              TextButton.icon(
                icon: const Icon(Icons.pause),
                label: Text(tr(state, 'dl_pause')),
                onPressed: () => _control(item, 'pauseDownload'),
              ),
            if (status == 'paused' || status == 'failed' || status == 'error')
              TextButton.icon(
                icon: const Icon(Icons.play_arrow),
                label: Text(tr(state, 'dl_resume')),
                onPressed: () => _control(item, 'resumeDownload'),
              ),
            if (status == 'active' || status == 'downloading' || status == 'paused')
              TextButton.icon(
                icon: const Icon(Icons.cancel_outlined),
                label: Text(tr(state, 'dl_cancel')),
                onPressed: () => _control(item, 'cancelDownload'),
              ),
            if (status == 'done' &&
                (item['path']?.toString().isNotEmpty ?? false))
              TextButton.icon(
                icon: const Icon(Icons.open_in_new),
                label: Text(tr(state, 'open')),
                onPressed: () =>
                    engineOpenExternal(state, 'file://${item['path']}'),
              ),
            TextButton.icon(
              icon: const Icon(Icons.delete_outline),
              label: Text(tr(state, 'delete')),
              onPressed: () async {
                final path = item['path']?.toString();
                setState(() => _items.removeAt(index));
                await _persist();
                if (path != null && path.isNotEmpty) {
                  try {
                    await File(path).delete();
                  } catch (_) {/* already gone / no permission */}
                }
              },
            ),
          ]),
        ],
      ),
    );
  }
}
