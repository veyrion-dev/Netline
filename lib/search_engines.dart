/// Search engines available on Android (pure, unit-tested).
///
/// Same set and URL templates as the desktop build
/// (lib/desktop/url_util.dart). Brave stays the default; the user's
/// choice is persisted by BrowserState.
class SearchEngineOption {
  const SearchEngineOption(this.id, this.label, this.badge, this.template);

  final String id;
  final String label;

  /// Single letter shown in the home search-bar badge.
  final String badge;

  /// Search URL template; contains %s for the encoded query.
  final String template;

  String searchUrl(String query) =>
      template.replaceAll('%s', Uri.encodeQueryComponent(query));
}

const List<SearchEngineOption> kSearchEngines = [
  SearchEngineOption(
      'brave', 'Brave Search', 'B', 'https://search.brave.com/search?q=%s'),
  SearchEngineOption(
      'duckduckgo', 'DuckDuckGo', 'D', 'https://duckduckgo.com/?q=%s'),
  SearchEngineOption(
      'google', 'Google', 'G', 'https://www.google.com/search?q=%s'),
  SearchEngineOption('bing', 'Bing', 'b', 'https://www.bing.com/search?q=%s'),
  SearchEngineOption('startpage', 'Startpage', 'S',
      'https://www.startpage.com/sp/search?query=%s'),
];

const String kDefaultSearchEngine = 'brave';

/// Unknown ids (e.g. from an older/newer build) fall back to Brave.
SearchEngineOption searchEngineById(String id) => kSearchEngines.firstWhere(
      (e) => e.id == id,
      orElse: () => kSearchEngines.first,
    );
