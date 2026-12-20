// Address-bar interpretation + search engines (pure, unit-tested).

class SearchEngine {
  const SearchEngine(this.id, this.label, this.template);
  final String id;
  final String label;
  final String template; // contains %s
  String searchUrl(String query) =>
      template.replaceAll('%s', Uri.encodeQueryComponent(query));
}

const List<SearchEngine> kSearchEngines = [
  SearchEngine('duckduckgo', 'DuckDuckGo', 'https://duckduckgo.com/?q=%s'),
  SearchEngine('brave', 'Brave', 'https://search.brave.com/search?q=%s'),
  SearchEngine('google', 'Google', 'https://www.google.com/search?q=%s'),
  SearchEngine('bing', 'Bing', 'https://www.bing.com/search?q=%s'),
  SearchEngine('startpage', 'Startpage',
      'https://www.startpage.com/sp/search?query=%s'),
];

SearchEngine engineById(String id) => kSearchEngines.firstWhere(
      (e) => e.id == id,
      orElse: () => kSearchEngines.first,
    );

final _hostLike = RegExp(
    r'^([a-zA-Z0-9-]+\.)+[a-zA-Z]{2,}(:\d+)?([/?#].*)?$');
final _ipv4 = RegExp(r'^\d{1,3}(\.\d{1,3}){3}(:\d+)?([/?#].*)?$');

/// Turns address-bar text into a URL: explicit schemes pass through,
/// host-like input gets https:// (http:// for localhost), everything else
/// becomes a search on [engine].
String normalizeInput(String raw, SearchEngine engine) {
  final input = raw.trim();
  if (input.isEmpty) return 'about:blank';
  final lower = input.toLowerCase();
  if (lower.startsWith('http://') ||
      lower.startsWith('https://') ||
      lower.startsWith('about:') ||
      lower.startsWith('file://') ||
      lower.startsWith('data:') ||
      lower.startsWith('view-source:')) {
    return input;
  }
  if (lower == 'localhost' || lower.startsWith('localhost:') ||
      lower.startsWith('localhost/')) {
    return 'http://$input';
  }
  if (!input.contains(' ') &&
      (_hostLike.hasMatch(input) || _ipv4.hasMatch(input))) {
    return 'https://$input';
  }
  return engine.searchUrl(input);
}

/// Display host for a URL ('' when none).
String hostOfUrl(String url) {
  final uri = Uri.tryParse(url);
  return uri?.host.toLowerCase() ?? '';
}

/// True for pages where the shield/zoom/find controls make sense.
bool isWebUrl(String url) =>
    url.startsWith('http://') || url.startsWith('https://');
