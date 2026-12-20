/// Unit tests for Netline feature logic (no network).
import 'package:flutter_test/flutter_test.dart';
import 'package:netline/features/feature_strings.dart';
import 'package:netline/features/logic.dart';

void main() {
  group('extractOtpCodes', () {
    test('keyword-proximate code ranks first', () {
      final codes = extractOtpCodes(
          'Your verification code is 482913. Order 77120 confirmed in 2026.');
      expect(codes.first, '482913');
    });
    test('arabic keyword + grouped code normalized', () {
      final codes = extractOtpCodes('رمز التحقق الخاص بك هو 123 456 لا تشاركه');
      expect(codes, contains('123456'));
    });
    test('hyphenated code normalized', () {
      expect(extractOtpCodes('code: 12-34-56'), contains('123456'));
    });
    test('years and long runs ignored', () {
      final codes = extractOtpCodes('In 2026 call 01001234567 for help');
      expect(codes, isNot(contains('2026')));
      expect(codes, isNot(contains('01001234567')));
    });
    test('empty text -> no codes', () {
      expect(extractOtpCodes(''), isEmpty);
      expect(extractOtpCodes('hello world'), isEmpty);
    });
    test('de-duplicated', () {
      final codes = extractOtpCodes('code 555111 and again 555111');
      expect(codes.where((c) => c == '555111').length, 1);
    });
  });

  group('backoffDelay (429)', () {
    test('exponential growth', () {
      expect(backoffDelay(0), const Duration(seconds: 2));
      expect(backoffDelay(1), const Duration(seconds: 4));
      expect(backoffDelay(2), const Duration(seconds: 8));
    });
    test('capped', () {
      expect(backoffDelay(20), const Duration(seconds: 60));
    });
    test('Retry-After wins when larger', () {
      expect(backoffDelay(0, retryAfterSeconds: 30),
          const Duration(seconds: 30));
      expect(backoffDelay(3, retryAfterSeconds: 1),
          const Duration(seconds: 16));
    });
    test('jitter added', () {
      expect(backoffDelay(0, jitterMs: 500),
          const Duration(milliseconds: 2500));
    });
  });

  group('adblock matching', () {
    const rules = [
      '! comment',
      '||ads.example.com^',
      '||tracker.net/pixel',
      '/banner*.gif',
      '@@||ads.example.com/allowed',
      '##.ad-banner',
      'news.site##.promo',
      'other.site##.sidebar-ad',
    ];
    test('domain rule blocks subdomains', () {
      expect(isUrlBlocked('https://ads.example.com/x.js', rules), isTrue);
      expect(isUrlBlocked('https://cdn.ads.example.com/x.js', rules), isTrue);
      expect(isUrlBlocked('https://example.com/x.js', rules), isFalse);
      expect(isUrlBlocked('https://notads.example.com.evil.com/', rules),
          isFalse);
    });
    test('exception wins', () {
      expect(
          isUrlBlocked('https://ads.example.com/allowed/page', rules), isFalse);
    });
    test('path rule', () {
      expect(isUrlBlocked('https://tracker.net/pixel.gif', rules), isTrue);
      expect(isUrlBlocked('https://tracker.net/other', rules), isFalse);
    });
    test('wildcard substring', () {
      expect(isUrlBlocked('https://x.com/banner123.gif', rules), isTrue);
    });
    test('cosmetic selectors', () {
      expect(cosmeticSelectorsFor('news.site', rules),
          containsAll(['.ad-banner', '.promo']));
      expect(cosmeticSelectorsFor('news.site', rules),
          isNot(contains('.sidebar-ad')));
      expect(cosmeticSelectorsFor('random.org', rules), ['.ad-banner']);
    });
  });

  group('sync package crypto', () {
    test('roundtrip', () {
      final pkg = encryptSyncPackage(
          '{"bookmarks":[{"title":"أ","url":"https://example.com"}]}',
          'correct horse battery',
          iterations: 1000);
      expect(pkg, contains('netline-sync'));
      expect(pkg, isNot(contains('example.com')));
      final plain = decryptSyncPackage(pkg, 'correct horse battery');
      expect(plain, contains('example.com'));
      expect(plain, contains('أ'));
    });
    test('wrong passphrase throws', () {
      final pkg = encryptSyncPackage('secret', 'right-pass', iterations: 1000);
      expect(() => decryptSyncPackage(pkg, 'wrong-pass'),
          throwsFormatException);
    });
    test('tampered package throws', () {
      final pkg = encryptSyncPackage('secret', 'right-pass', iterations: 1000);
      final tampered = pkg.replaceFirst(RegExp(r'"data":"[A-Za-z0-9+/=]{4}'),
          '"data":"AAAA');
      expect(() => decryptSyncPackage(tampered, 'right-pass'),
          throwsFormatException);
    });
    test('garbage throws', () {
      expect(() => decryptSyncPackage('not json', 'x'), throwsFormatException);
      expect(() => decryptSyncPackage('{"app":"other"}', 'x'),
          throwsFormatException);
    });
    test('random salt/iv: same input encrypts differently', () {
      final a = encryptSyncPackage('same', 'pass-pass', iterations: 1000);
      final b = encryptSyncPackage('same', 'pass-pass', iterations: 1000);
      expect(a, isNot(b));
    });
  });

  group('RSS/Atom parsing', () {
    test('RSS 2.0 with CDATA and entities', () {
      const xml = '''<?xml version="1.0"?><rss><channel>
        <item><title><![CDATA[Hello &amp; welcome]]></title>
        <link>https://example.com/1</link>
        <pubDate>Sun, 20 Dec 2026</pubDate>
        <description>First &lt;post&gt;</description></item>
        <item><title>Second</title><link>https://example.com/2</link></item>
        </channel></rss>''';
      final items = parseFeed(xml);
      expect(items.length, 2);
      expect(items.first.title, 'Hello & welcome');
      expect(items.first.link, 'https://example.com/1');
      expect(items.first.summary, 'First <post>');
    });
    test('Atom entries with href links', () {
      const xml = '''<feed xmlns="http://www.w3.org/2005/Atom">
        <entry><title>Atom post</title>
        <link href="https://example.com/a"/>
        <updated>2026-12-20T00:00:00Z</updated>
        <summary>Sum</summary></entry></feed>''';
      final items = parseFeed(xml);
      expect(items.length, 1);
      expect(items.first.link, 'https://example.com/a');
      expect(items.first.title, 'Atom post');
    });
    test('invalid feed -> empty', () {
      expect(parseFeed('<html><body>nope</body></html>'), isEmpty);
    });
  });

  group('text helpers', () {
    test('htmlToText strips tags/scripts', () {
      final t = htmlToText(
          '<p>Hello <b>world</b></p><script>evil()</script><p>Line&nbsp;2</p>');
      expect(t, contains('Hello world'));
      expect(t, contains('Line 2'));
      expect(t, isNot(contains('evil')));
    });
    test('formatBytes', () {
      expect(formatBytes(512), '512 B');
      expect(formatBytes(2048), '2.0 KB');
      expect(formatBytes(5 * 1024 * 1024), '5.0 MB');
    });
    test('compact count like Brave stats', () {
      expect(formatCompactCount(0), '0');
      expect(formatCompactCount(999), '999');
      expect(formatCompactCount(4400), '4.4k');
      expect(formatCompactCount(120000), '120k');
      expect(formatCompactCount(1500000), '1.5M');
      expect(formatDurationShort(estimatedTimeSaved(600)), '3m');
    });
    test('estimate is linear and labeled by caller', () {
      expect(estimatedBytesSaved(0), 0);
      expect(estimatedBytesSaved(100), 100 * 45 * 1024);
    });
  });

  group('feature strings', () {
    test('every key has complete ar+en', () {
      for (final e in featureStrings.entries) {
        expect(e.value['en'], isNotNull, reason: '${e.key} missing en');
        expect(e.value['ar'], isNotNull, reason: '${e.key} missing ar');
        expect(e.value['en']!.isNotEmpty, isTrue, reason: e.key);
        expect(e.value['ar']!.isNotEmpty, isTrue, reason: e.key);
      }
    });
  });
}
