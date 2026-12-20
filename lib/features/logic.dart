/// Pure, network-free logic for Netline features (agent C).
/// OTP extraction, 429 backoff, simplified Adblock filter matching,
/// sync-package encryption (PBKDF2-HMAC-SHA256 + AES-GCM via pointycastle),
/// RSS/Atom parsing and small text helpers. Unit-tested in test/features_test.dart.
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:pointycastle/export.dart';

// ---------------------------------------------------------------- OTP ------
/// Extract likely one-time codes from [text], best first, de-duplicated.
/// Codes near keywords (code/otp/verification/رمز/كود…) rank first; then
/// grouped codes (123 456 / 123-456); then bare 4–8 digit runs. Years and
/// long digit runs (phone numbers, ids) are ignored.
List<String> extractOtpCodes(String text) {
  if (text.isEmpty) return const [];
  final scored = <String, int>{};
  void add(String code, int score) {
    if (code.length < 4 || code.length > 8) return;
    if (code.length == 4) {
      final n = int.tryParse(code) ?? 0;
      if (n >= 1900 && n <= 2099) return; // likely a year
    }
    if ((scored[code] ?? -1) < score) scored[code] = score;
  }

  final lower = text.toLowerCase();
  const keywords = [
    'code', 'otp', 'verification', 'verify', 'passcode', 'pin',
    'رمز', 'كود', 'التحقق', 'تأكيد', 'الدخول',
  ];
  // Keyword-proximate codes: search a window after each keyword.
  for (final kw in keywords) {
    var from = 0;
    while (true) {
      final i = lower.indexOf(kw, from);
      if (i < 0) break;
      final end = min(text.length, i + kw.length + 60);
      final window = text.substring(i, end);
      for (final m in RegExp(r'\d[\d\s\-]{2,}\d').allMatches(window)) {
        add(m.group(0)!.replaceAll(RegExp(r'[\s\-]'), ''), 100);
      }
      from = i + kw.length;
    }
  }
  // Grouped codes anywhere: 123 456, 12-34-56 …
  for (final m in RegExp(r'\b\d{2,4}(?:[\s\-]\d{2,4}){1,2}\b').allMatches(text)) {
    add(m.group(0)!.replaceAll(RegExp(r'[\s\-]'), ''), 50);
  }
  // Bare runs of 4–8 digits not part of a longer run.
  for (final m in RegExp(r'(?<!\d)\d{4,8}(?!\d)').allMatches(text)) {
    add(m.group(0)!, 10);
  }
  final out = scored.entries.toList()
    ..sort((a, b) => b.value.compareTo(a.value));
  return out.map((e) => e.key).toList();
}

// ------------------------------------------------------------- backoff -----
/// Exponential backoff for HTTP 429 (and transient failures).
/// [attempt] starts at 0. Honors a server Retry-After (seconds) when larger.
/// [jitterMs] is added as-is (caller supplies randomness; pure for tests).
Duration backoffDelay(
  int attempt, {
  Duration base = const Duration(seconds: 2),
  Duration cap = const Duration(seconds: 60),
  int? retryAfterSeconds,
  int jitterMs = 0,
}) {
  final exp = base.inMilliseconds * (1 << min(attempt, 10));
  var ms = min(exp, cap.inMilliseconds);
  if (retryAfterSeconds != null) {
    ms = max(ms, retryAfterSeconds * 1000);
  }
  return Duration(milliseconds: ms + max(0, jitterMs));
}

// ------------------------------------------------------------- adblock -----
/// Simplified Adblock Plus filter matching (network rules + cosmetic).
/// Supported: `||domain^`, `||domain/path`, `|https://…`, plain substring,
/// `*` wildcard, `^` separator, `@@` exceptions, `##selector` cosmetic,
/// `domain##selector`. Comments (`!`) and element-hiding exceptions ignored.
class AdblockRule {
  AdblockRule(this.raw);
  final String raw;
  bool get isComment => raw.trim().isEmpty || raw.trim().startsWith('!');
  bool get isException => raw.startsWith('@@');
  bool get isCosmetic => raw.contains('##') && !raw.contains('#@#');
  String get pattern => isException ? raw.substring(2) : raw;
}

String _hostOf(String url) {
  try {
    return Uri.parse(url).host.toLowerCase();
  } catch (_) {
    return '';
  }
}

bool _ruleMatchesUrl(String pattern, String url) {
  final lowerUrl = url.toLowerCase();
  var p = pattern.trim().toLowerCase();
  // Strip options after $ (e.g. $script,third-party) — not modeled here.
  final dollar = p.indexOf(r'$');
  if (dollar >= 0) p = p.substring(0, dollar);
  if (p.isEmpty) return false;

  if (p.startsWith('||')) {
    // Domain-anchored: ||example.com^ or ||example.com/path
    final rest = p.substring(2);
    final slash = rest.indexOf('/');
    final caret = rest.indexOf('^');
    var domainEnd = rest.length;
    if (slash >= 0) domainEnd = min(domainEnd, slash);
    if (caret >= 0) domainEnd = min(domainEnd, caret);
    final domain = rest.substring(0, domainEnd);
    final host = _hostOf(url);
    if (host != domain && !host.endsWith('.$domain')) return false;
    if (slash >= 0) {
      final pathPart = rest.substring(slash);
      final uri = Uri.tryParse(url);
      final path = (uri?.path ?? '').toLowerCase();
      return _wildcardMatch(pathPart, path) ||
          lowerUrl.contains(pathPart.replaceAll('*', ''));
    }
    return true;
  }
  if (p.startsWith('|')) {
    return _wildcardMatch(p.substring(1), lowerUrl, anchoredStart: true);
  }
  if (p.contains('*') || p.contains('^')) {
    return _wildcardMatch(p, lowerUrl);
  }
  return lowerUrl.contains(p);
}

bool _wildcardMatch(String pattern, String text, {bool anchoredStart = false}) {
  final buf = StringBuffer(anchoredStart ? '^' : '');
  for (final ch in pattern.split('')) {
    if (ch == '*') {
      buf.write('.*');
    } else if (ch == '^') {
      buf.write(r'(?:[^a-zA-Z0-9_\-.%]|$)');
    } else {
      buf.write(RegExp.escape(ch));
    }
  }
  return RegExp(buf.toString()).hasMatch(text);
}

/// True if [url] is blocked by [rules] (exceptions win over blocks).
bool isUrlBlocked(String url, List<String> rules) {
  var blocked = false;
  for (final raw in rules) {
    final rule = AdblockRule(raw.trim());
    if (rule.isComment || rule.isCosmetic) continue;
    if (!_ruleMatchesUrl(rule.pattern, url)) continue;
    if (rule.isException) return false;
    blocked = true;
  }
  return blocked;
}

/// Cosmetic selectors (`##.ad-banner`, `example.com##.promo`) applying to [host].
List<String> cosmeticSelectorsFor(String host, List<String> rules) {
  final h = host.toLowerCase();
  final out = <String>[];
  for (final raw in rules) {
    final r = raw.trim();
    final i = r.indexOf('##');
    if (i < 0 || r.contains('#@#')) continue;
    final domains = r.substring(0, i).trim();
    final selector = r.substring(i + 2).trim();
    if (selector.isEmpty) continue;
    if (domains.isEmpty) {
      out.add(selector);
      continue;
    }
    for (final d in domains.split(',')) {
      final dom = d.trim().toLowerCase();
      if (dom.isEmpty || dom.startsWith('~')) continue;
      if (h == dom || h.endsWith('.$dom')) {
        out.add(selector);
        break;
      }
    }
  }
  return out;
}

// ------------------------------------------------------------ sync crypto --
const int syncKdfIterations = 210000; // PBKDF2-HMAC-SHA256 (OWASP-ish)

Uint8List _randomBytes(int n) {
  final rnd = FortunaRandom();
  final seed = Uint8List.fromList(
      List.generate(32, (_) => Random.secure().nextInt(256)));
  rnd.seed(KeyParameter(seed));
  return rnd.nextBytes(n);
}

Uint8List _deriveKey(String passphrase, Uint8List salt, int iterations) {
  final derivator = PBKDF2KeyDerivator(HMac(SHA256Digest(), 64));
  derivator.init(Pbkdf2Parameters(salt, iterations, 32));
  return derivator.process(Uint8List.fromList(utf8.encode(passphrase)));
}

Uint8List _aesGcm(bool encrypt, Uint8List key, Uint8List iv, Uint8List input) {
  final cipher = GCMBlockCipher(AESEngine());
  cipher.init(
      encrypt, AEADParameters(KeyParameter(key), 128, iv, Uint8List(0)));
  final out = Uint8List(input.length + 16);
  var len = cipher.processBytes(input, 0, input.length, out, 0);
  len += cipher.doFinal(out, len);
  return Uint8List.sublistView(out, 0, len);
}

/// Encrypt [plaintext] into a self-describing JSON envelope string.
/// Random salt+IV each call; only the passphrase can open it.
String encryptSyncPackage(String plaintext, String passphrase,
    {int iterations = syncKdfIterations}) {
  final salt = _randomBytes(16);
  final iv = _randomBytes(12);
  final key = _deriveKey(passphrase, salt, iterations);
  final cipher = _aesGcm(true, key, iv, Uint8List.fromList(utf8.encode(plaintext)));
  return jsonEncode({
    'app': 'netline-sync',
    'v': 1,
    'kdf': 'PBKDF2-HMAC-SHA256',
    'iter': iterations,
    'salt': base64Encode(salt),
    'iv': base64Encode(iv),
    'data': base64Encode(cipher),
  });
}

/// Decrypt an envelope from [encryptSyncPackage].
/// Throws [FormatException] on wrong passphrase / tampering / bad format.
String decryptSyncPackage(String envelope, String passphrase) {
  final Object? decoded;
  try {
    decoded = jsonDecode(envelope);
  } catch (_) {
    throw const FormatException('not a Netline sync package');
  }
  if (decoded is! Map || decoded['app'] != 'netline-sync') {
    throw const FormatException('not a Netline sync package');
  }
  try {
    final salt = base64Decode(decoded['salt'] as String);
    final iv = base64Decode(decoded['iv'] as String);
    final data = base64Decode(decoded['data'] as String);
    final iter = (decoded['iter'] as num?)?.toInt() ?? syncKdfIterations;
    final key = _deriveKey(passphrase, Uint8List.fromList(salt), iter);
    final plain = _aesGcm(false, key, Uint8List.fromList(iv),
        Uint8List.fromList(data));
    return utf8.decode(plain);
  } on FormatException {
    rethrow;
  } catch (_) {
    // GCM tag mismatch etc. — never leak which part failed.
    throw const FormatException('wrong passphrase or corrupted backup');
  }
}

// ------------------------------------------------------------------ RSS ----
class RssItem {
  RssItem({required this.title, required this.link, this.date, this.summary});
  final String title;
  final String link;
  final String? date;
  final String? summary;
}

String decodeXmlEntities(String s) => s
    .replaceAll('&amp;', '&')
    .replaceAll('&lt;', '<')
    .replaceAll('&gt;', '>')
    .replaceAll('&quot;', '"')
    .replaceAll('&apos;', "'")
    .replaceAllMapped(RegExp(r'&#(\d+);'),
        (m) => String.fromCharCode(int.tryParse(m.group(1)!) ?? 32))
    .replaceAllMapped(RegExp(r'&#x([0-9a-fA-F]+);'),
        (m) => String.fromCharCode(int.tryParse(m.group(1)!, radix: 16) ?? 32));

String _tagText(String block, String tag) {
  final m = RegExp('<$tag(?:\\s[^>]*)?>(.*?)</$tag>',
          dotAll: true, caseSensitive: false)
      .firstMatch(block);
  if (m == null) return '';
  var v = m.group(1)!.trim();
  final cdata = RegExp(r'<!\[CDATA\[(.*?)\]\]>', dotAll: true).firstMatch(v);
  if (cdata != null) v = cdata.group(1)!.trim();
  return decodeXmlEntities(v.replaceAll(RegExp(r'<[^>]+>'), '')).trim();
}

/// Parse RSS 2.0 `<item>` and Atom `<entry>` feeds without an XML package.
List<RssItem> parseFeed(String xml) {
  final items = <RssItem>[];
  final blocks = RegExp(r'<(item|entry)(?:\s[^>]*)?>(.*?)</\1>',
          dotAll: true, caseSensitive: false)
      .allMatches(xml);
  for (final b in blocks) {
    final block = b.group(2)!;
    var link = _tagText(block, 'link');
    if (link.isEmpty) {
      // Atom: <link href="…"/>
      final m = RegExp(r'<link[^>]*href="([^"]+)"', caseSensitive: false)
          .firstMatch(block);
      link = m?.group(1) ?? '';
    }
    final title = _tagText(block, 'title');
    if (title.isEmpty && link.isEmpty) continue;
    items.add(RssItem(
      title: title.isEmpty ? link : title,
      link: link,
      date: _tagText(block, 'pubDate').isNotEmpty
          ? _tagText(block, 'pubDate')
          : (_tagText(block, 'updated').isNotEmpty
              ? _tagText(block, 'updated')
              : _tagText(block, 'published')),
      summary: _tagText(block, 'description').isNotEmpty
          ? _tagText(block, 'description')
          : _tagText(block, 'summary'),
    ));
  }
  return items;
}

// -------------------------------------------------------------- text misc --
/// Strip HTML to readable plain text (mail bodies, page text cleanup).
String htmlToText(String html) {
  var s = html
      .replaceAll(RegExp(r'<script.*?</script>', dotAll: true, caseSensitive: false), ' ')
      .replaceAll(RegExp(r'<style.*?</style>', dotAll: true, caseSensitive: false), ' ')
      .replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n')
      .replaceAll(RegExp(r'</(p|div|tr|li|h[1-6])>', caseSensitive: false), '\n')
      .replaceAll(RegExp(r'<[^>]+>'), ' ');
  s = decodeXmlEntities(s).replaceAll('&nbsp;', ' ');
  return s
      .split('\n')
      .map((l) => l.replaceAll(RegExp(r'[ \t]+'), ' ').trim())
      .where((l) => l.isNotEmpty)
      .join('\n');
}

String formatBytes(num bytes) {
  if (bytes < 1024) return '${bytes.toInt()} B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
  if (bytes < 1024 * 1024 * 1024) {
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }
  return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
}

/// Estimated data saved by blocking — an estimate, labeled as such in UI.
int estimatedBytesSaved(int blockedCount) => blockedCount * 45 * 1024;

/// Estimated loading time saved — an estimate, labeled as such in UI.
Duration estimatedTimeSaved(int blockedCount) =>
    Duration(milliseconds: blockedCount * 300);

String formatDurationShort(Duration d) {
  if (d.inSeconds < 60) return '${d.inSeconds}s';
  if (d.inMinutes < 60) return '${d.inMinutes}m';
  return '${d.inHours}h ${d.inMinutes % 60}m';
}

String hostOf(String url) => _hostOf(url);

/// Compact count like Brave's stats: 999, 4.4k, 1.2M.
String formatCompactCount(int n) {
  if (n < 1000) return '$n';
  if (n < 1000000) {
    final v = n / 1000;
    return '${v >= 100 ? v.toStringAsFixed(0) : v.toStringAsFixed(1)}k';
  }
  final v = n / 1000000;
  return '${v >= 100 ? v.toStringAsFixed(0) : v.toStringAsFixed(1)}M';
}
