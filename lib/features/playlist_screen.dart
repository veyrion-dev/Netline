/// Offline playlist: media detected on the current page (engine
/// mediaDetected events + a page scan) or added by URL, downloaded for
/// offline via the engine, played in background via engine.playMedia.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';

import '../state.dart';
import 'common.dart';

const _playlistKey = 'playlist';

class PlaylistScreen extends StatefulWidget {
  const PlaylistScreen({super.key, required this.state});
  final BrowserState state;
  @override
  State<PlaylistScreen> createState() => _PlaylistScreenState();
}

class _PlaylistScreenState extends State<PlaylistScreen> {
  BrowserState get state => widget.state;
  List<Map<String, dynamic>> _items = [];
  List<Map<String, dynamic>> _detected = [];
  final _urlCtrl = TextEditingController();
  StreamSubscription<Map<dynamic, dynamic>>? _sub;
  String? _playingUrl;
  bool _playing = false;
  Timer? _poll;

  @override
  void initState() {
    super.initState();
    _load();
    _detected = state.active.mediaItems;
    _sub = engineEvents(state).listen(_onEvent);
    _scanPage();
    _poll = Timer.periodic(const Duration(seconds: 2), (_) => _pollMedia());
  }

  @override
  void dispose() {
    _sub?.cancel();
    _poll?.cancel();
    _urlCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    _items = await storeGetJsonList(state, _playlistKey);
    if (mounted) setState(() {});
  }

  Future<void> _persist() => storeSetJsonList(state, _playlistKey, _items);

  void _onEvent(Map<dynamic, dynamic> e) {
    switch (e['type']) {
      case 'mediaDetected':
        final items = (e['items'] as List? ?? [])
            .whereType<Map>()
            .map((m) => m.map((k, v) => MapEntry(k.toString(), v)))
            .toList();
        if (mounted && items.isNotEmpty) {
          setState(() => _detected = items);
        }
        break;
      case 'downloadDone':
        final id = e['id']?.toString();
        var changed = false;
        for (final item in _items) {
          if (item['downloadId']?.toString() == id) {
            item['path'] = e['path']?.toString();
            item['downloading'] = false;
            changed = true;
          }
        }
        if (changed) {
          _persist();
          if (mounted) setState(() {});
        }
        break;
      case 'downloadError':
        final id = e['id']?.toString();
        for (final item in _items) {
          if (item['downloadId']?.toString() == id) {
            item['downloading'] = false;
          }
        }
        _persist();
        if (mounted) setState(() {});
        break;
    }
  }

  Future<void> _scanPage() async {
    try {
      final raw = await engineEval(state, '''
JSON.stringify(Array.from(document.querySelectorAll('video,audio')).map(function(el){
  var src = el.currentSrc || el.src || (el.querySelector('source')||{}).src || '';
  return {url: src, kind: el.tagName.toLowerCase(), title: document.title};
}).filter(function(x){ return x.url && x.url.indexOf('blob:') !== 0; }))
''');
      if (raw == null || raw.isEmpty) return;
      var s = raw;
      if (s.startsWith('"')) s = jsonDecode(s) as String;
      final decoded = jsonDecode(s);
      if (decoded is List && decoded.isNotEmpty && mounted) {
        setState(
          () => _detected = decoded
              .whereType<Map>()
              .map((m) => m.map((k, v) => MapEntry(k.toString(), v)))
              .toList(),
        );
      }
    } catch (_) {
      /* detection is best-effort; events also feed this */
    }
  }

  Future<void> _pollMedia() async {
    try {
      final r = await engineCall(state, 'mediaState', [], {});
      if (r is Map && mounted) {
        setState(() => _playing = r['playing'] == true);
      }
    } catch (_) {
      /* engine may not report yet */
    }
  }

  bool _isVideo(Map<String, dynamic> item) {
    final kind = item['kind']?.toString() ?? '';
    if (kind.isNotEmpty) return kind.contains('video');
    final url = item['url'].toString().toLowerCase();
    return url.contains('.mp4') ||
        url.contains('.webm') ||
        url.contains('.mkv');
  }

  Future<void> _addItem(String url, String title, String kind) async {
    if (_items.any((i) => i['url'] == url)) {
      state.toast(tr(state, 'done'));
      return;
    }
    setState(
      () => _items = [
        {
          'url': url,
          'title': title.isEmpty ? url : title,
          'kind': kind,
          'path': null,
          'downloading': false,
        },
        ..._items,
      ],
    );
    await _persist();
  }

  Future<void> _download(int index) async {
    final item = _items[index];
    final id = 'pl-${DateTime.now().millisecondsSinceEpoch}';
    final url = item['url'].toString();
    var filename = Uri.tryParse(url)?.pathSegments.lastOrNull ?? 'media';
    if (!filename.contains('.')) {
      filename = '$filename.${_isVideo(item) ? 'mp4' : 'mp3'}';
    }
    setState(() {
      item['downloadId'] = id;
      item['downloading'] = true;
    });
    await _persist();
    try {
      await engineCall(
        state,
        'startDownload',
        [id, url, filename],
        {
          #id: id,
          #url: url,
          #filename: filename,
          #cookie: null,
          #userAgent: null,
          #referer: state.active.url,
        },
      );
    } catch (_) {
      setState(() => item['downloading'] = false);
      await _persist();
      state.toast(tr(state, 'failed'));
    }
  }

  Future<void> _play(Map<String, dynamic> item) async {
    final path = (item['path']?.toString().isNotEmpty ?? false)
        ? item['path'].toString()
        : item['url'].toString();
    try {
      await engineCall(
        state,
        'playMedia',
        [path, item['title'].toString(), _isVideo(item)],
        {
          #path: path,
          #title: item['title'].toString(),
          #isVideo: _isVideo(item),
        },
      );
      setState(() {
        _playingUrl = item['url'].toString();
        _playing = true;
      });
    } catch (_) {
      state.toast(tr(state, 'failed'));
    }
  }

  @override
  Widget build(BuildContext context) {
    return FeatureScaffold(
      state: state,
      titleKey: 'pl_title',
      child: ListView(
        physics: listPhysics,
        padding: const EdgeInsets.all(16),
        children: [
          Text(
            tr(state, 'pl_detected'),
            style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 8),
          if (_detected.isEmpty)
            emptyNote(state, 'pl_none_detected')
          else
            for (final d in _detected) ...[
              FeatureCard(
                child: Row(
                  children: [
                    Icon(_isVideo(d) ? Icons.movie_outlined : Icons.music_note),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        (d['title']?.toString().isNotEmpty ?? false)
                            ? d['title'].toString()
                            : d['url'].toString(),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    FeatureButton(
                      label: tr(state, 'add'),
                      filled: false,
                      onPressed: () => _addItem(
                        d['url'].toString(),
                        d['title']?.toString() ?? '',
                        d['kind']?.toString() ?? '',
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
            ],
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _urlCtrl,
                  keyboardType: TextInputType.url,
                  decoration: InputDecoration(
                    labelText: tr(state, 'pl_add_url'),
                    border: const OutlineInputBorder(),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              FeatureButton(
                label: tr(state, 'add'),
                onPressed: () {
                  final url = _urlCtrl.text.trim();
                  if (url.isEmpty) return;
                  _urlCtrl.clear();
                  _addItem(url, '', '');
                },
              ),
            ],
          ),
          const SizedBox(height: 20),
          if (_playingUrl != null)
            FeatureCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Icon(_playing ? Icons.pause_circle : Icons.play_circle),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          _playing
                              ? tr(state, 'pl_play')
                              : tr(state, 'pl_pause'),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      FeatureButton(
                        label: _playing
                            ? tr(state, 'pl_pause')
                            : tr(state, 'pl_play'),
                        filled: false,
                        onPressed: () async {
                          if (_playing) {
                            await engineCall(state, 'pauseMedia', [], {});
                            setState(() => _playing = false);
                          } else {
                            await state.engine.resumeMedia();
                            setState(() => _playing = true);
                          }
                        },
                      ),
                      FeatureButton(
                        label: state.lang == 'ar'
                            ? 'صورة داخل صورة'
                            : 'Picture-in-picture',
                        filled: false,
                        onPressed: () async {
                          final ok = await state.engine.playlistPip();
                          if (!ok) state.toast(tr(state, 'failed'));
                        },
                      ),
                      FeatureButton(
                        label: tr(state, 'pl_stop'),
                        filled: false,
                        onPressed: () async {
                          await engineCall(state, 'stopMedia', [], {});
                          setState(() {
                            _playing = false;
                            _playingUrl = null;
                          });
                        },
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    state.lang == 'ar'
                        ? 'الفيديو يستمر في الخلفية/الصورة داخل صورة مع تحكم من الإشعار وشاشة القفل بقدر ما يسمح أندرويد.'
                        : 'Video continues in background/PiP with notification and lock-screen controls as far as Android allows.',
                    style: const TextStyle(fontSize: 12.5),
                  ),
                ],
              ),
            ),
          const SizedBox(height: 12),
          if (_items.isEmpty)
            emptyNote(state, 'pl_empty')
          else
            for (var i = 0; i < _items.length; i++) ...[
              FeatureCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(
                          _isVideo(_items[i])
                              ? Icons.movie_outlined
                              : Icons.music_note,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            _items[i]['title'].toString(),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      _items[i]['downloading'] == true
                          ? tr(state, 'pl_downloading')
                          : ((_items[i]['path']?.toString().isNotEmpty ?? false)
                                ? tr(state, 'pl_ready')
                                : tr(state, 'pl_stream_only')),
                      style: const TextStyle(fontSize: 12.5),
                    ),
                    Wrap(
                      spacing: 4,
                      children: [
                        TextButton.icon(
                          icon: const Icon(Icons.play_arrow),
                          label: Text(tr(state, 'pl_play')),
                          onPressed: () => _play(_items[i]),
                        ),
                        if (!(_items[i]['path']?.toString().isNotEmpty ??
                                false) &&
                            _items[i]['downloading'] != true)
                          TextButton.icon(
                            icon: const Icon(Icons.download_outlined),
                            label: Text(tr(state, 'pl_download')),
                            onPressed: () => _download(i),
                          ),
                        TextButton.icon(
                          icon: const Icon(Icons.delete_outline),
                          label: Text(tr(state, 'delete')),
                          onPressed: () async {
                            setState(() => _items.removeAt(i));
                            await _persist();
                          },
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
            ],
        ],
      ),
    );
  }
}
