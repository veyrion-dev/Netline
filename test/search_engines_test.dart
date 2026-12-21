import 'package:flutter_test/flutter_test.dart';
import 'package:netline/search_engines.dart';

void main() {
  test('all five engines present, Brave is the default', () {
    expect(kSearchEngines.map((e) => e.id),
        ['brave', 'duckduckgo', 'google', 'bing', 'startpage']);
    expect(kDefaultSearchEngine, 'brave');
    expect(searchEngineById(kDefaultSearchEngine).label, 'Brave Search');
  });

  test('search URLs match desktop templates and encode the query', () {
    expect(searchEngineById('google').searchUrl('a b&c'),
        'https://www.google.com/search?q=a+b%26c');
    expect(searchEngineById('bing').searchUrl('x'),
        'https://www.bing.com/search?q=x');
    expect(searchEngineById('startpage').searchUrl('x'),
        'https://www.startpage.com/sp/search?query=x');
    expect(searchEngineById('duckduckgo').searchUrl('x'),
        'https://duckduckgo.com/?q=x');
    expect(searchEngineById('brave').searchUrl('x'),
        'https://search.brave.com/search?q=x');
  });

  test('unknown engine id falls back to Brave', () {
    expect(searchEngineById('nope').id, 'brave');
    expect(searchEngineById('').id, 'brave');
  });
}
