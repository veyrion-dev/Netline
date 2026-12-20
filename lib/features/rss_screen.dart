/// RSS/Atom news: default feeds + user feeds, real XML fetch/parse,
/// RssHomeSection for the home screen, RssSettingsScreen to manage feeds.
import 'package:flutter/material.dart';

import '../state.dart';
import 'common.dart';
import 'logic.dart';

const _feedsKey = 'rss_feeds';

const defaultFeeds = <Map<String, String>>[
  {'name': 'BBC Arabic', 'url': 'https://feeds.bbci.co.uk/arabic/rss.xml'},
  {'name': 'BBC News', 'url': 'https://feeds.bbci.co.uk/news/rss.xml'},
  {
    'name': 'Al Jazeera',
    'url': 'https://www.aljazeera.com/xml/rss/all.xml'
  },
  {'name': 'Hacker News', 'url': 'https://hnrss.org/frontpage'},
];

Future<List<Map<String, dynamic>>> loadFeeds(BrowserState state) async {
  final stored = await storeGetJsonList(state, _feedsKey);
  if (stored.isEmpty) {
    final defaults =
        defaultFeeds.map((f) => Map<String, dynamic>.from(f)).toList();
    await storeSetJsonList(state, _feedsKey, defaults);
    return defaults;
  }
  return stored;
}

Future<List<RssItem>> fetchFeedItems(String url) async {
  final res = await httpText(url);
  if (res.status != 200) return [];
  return parseFeed(res.body);
}

/// Home-screen news section (used by agent B's home screen).
class RssHomeSection extends StatefulWidget {
  const RssHomeSection({super.key, required this.state});
  final BrowserState state;
  @override
  State<RssHomeSection> createState() => _RssHomeSectionState();
}

class _RssHomeSectionState extends State<RssHomeSection> {
  BrowserState get state => widget.state;
  List<RssItem> _items = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final feeds = await loadFeeds(state);
      final all = <RssItem>[];
      for (final feed in feeds.take(4)) {
        try {
          all.addAll((await fetchFeedItems(feed['url'].toString())).take(5));
        } catch (_) {/* one dead feed must not kill the section */}
      }
      _items = all.take(15).toList();
    } catch (_) {
      _items = [];
    }
    if (mounted) setState(() => _loading = false);
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: state.rtl ? TextDirection.rtl : TextDirection.ltr,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            Expanded(
              child: Text(tr(state, 'rss_latest'),
                  style: const TextStyle(
                      fontSize: 17, fontWeight: FontWeight.w700)),
            ),
            IconButton(
              icon: const Icon(Icons.refresh),
              tooltip: tr(state, 'refresh'),
              onPressed: _loading ? null : _load,
            ),
            IconButton(
              icon: const Icon(Icons.settings_outlined),
              tooltip: tr(state, 'rss_title'),
              onPressed: () => Navigator.of(context).push(MaterialPageRoute(
                  builder: (_) => RssSettingsScreen(state: state))),
            ),
          ]),
          if (_loading)
            const Padding(
              padding: EdgeInsets.all(16),
              child: Center(child: CircularProgressIndicator()),
            )
          else if (_items.isEmpty)
            emptyNote(state, 'rss_none')
          else
            for (final item in _items) ...[
              FeatureCard(
                onTap: () {
                  if (item.link.isNotEmpty) state.openTab(item.link);
                },
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(item.title,
                        style: const TextStyle(fontWeight: FontWeight.w600)),
                    if ((item.date ?? '').isNotEmpty)
                      Text(item.date!,
                          style: const TextStyle(fontSize: 12.5)),
                    if ((item.summary ?? '').isNotEmpty)
                      Text(item.summary!,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 13)),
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

class RssSettingsScreen extends StatefulWidget {
  const RssSettingsScreen({super.key, required this.state});
  final BrowserState state;
  @override
  State<RssSettingsScreen> createState() => _RssSettingsScreenState();
}

class _RssSettingsScreenState extends State<RssSettingsScreen> {
  BrowserState get state => widget.state;
  List<Map<String, dynamic>> _feeds = [];
  final _urlCtrl = TextEditingController();
  final _nameCtrl = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _urlCtrl.dispose();
    _nameCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    _feeds = await loadFeeds(state);
    if (mounted) setState(() {});
  }

  Future<void> _add() async {
    var url = _urlCtrl.text.trim();
    if (url.isEmpty) return;
    if (!url.startsWith('http')) url = 'https://$url';
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final items = await fetchFeedItems(url);
      if (items.isEmpty) {
        setState(() => _error = tr(state, 'rss_invalid'));
        return;
      }
      final name = _nameCtrl.text.trim().isEmpty
          ? hostOf(url)
          : _nameCtrl.text.trim();
      _feeds = [..._feeds, {'name': name, 'url': url}];
      await storeSetJsonList(state, _feedsKey, _feeds);
      _urlCtrl.clear();
      _nameCtrl.clear();
    } catch (_) {
      setState(() => _error = tr(state, 'no_connection'));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return FeatureScaffold(
      state: state,
      titleKey: 'rss_title',
      child: ListView(
        physics: listPhysics,
        padding: const EdgeInsets.all(16),
        children: [
          FeatureCard(
            child: Column(children: [
              TextField(
                controller: _nameCtrl,
                decoration: InputDecoration(labelText: tr(state, 'name')),
              ),
              TextField(
                controller: _urlCtrl,
                keyboardType: TextInputType.url,
                decoration:
                    InputDecoration(labelText: tr(state, 'rss_feed_url')),
              ),
              const SizedBox(height: 12),
              FeatureButton(
                label: tr(state, 'rss_add'),
                icon: Icons.rss_feed,
                onPressed: _busy ? null : _add,
              ),
              if (_error != null) ...[
                const SizedBox(height: 8),
                Text(_error!),
              ],
            ]),
          ),
          const SizedBox(height: 16),
          if (_feeds.isEmpty)
            emptyNote(state, 'rss_none')
          else
            for (var i = 0; i < _feeds.length; i++) ...[
              FeatureCard(
                child: Row(children: [
                  const Icon(Icons.rss_feed),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(_feeds[i]['name'].toString(),
                            style:
                                const TextStyle(fontWeight: FontWeight.w600)),
                        Text(_feeds[i]['url'].toString(),
                            style: const TextStyle(fontSize: 12.5)),
                      ],
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.delete_outline),
                    tooltip: tr(state, 'delete'),
                    onPressed: () async {
                      setState(() => _feeds.removeAt(i));
                      await storeSetJsonList(state, _feedsKey, _feeds);
                    },
                  ),
                ]),
              ),
              const SizedBox(height: 8),
            ],
        ],
      ),
    );
  }
}
