/// Netline v1.1 pure logic: bookmark/password import, media detection,
/// data-saver rules, session snapshots, encrypted tab payloads, AI provider
/// failover, QR classification, per-site autoplay and offline pages.
/// No Flutter imports: fully unit-testable (test/v11_logic_test.dart).
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:pointycastle/export.dart';

import 'logic.dart' show decodeXmlEntities;

// ------------------------------------------------------- bookmark import ---

/// One bookmark from a Netscape HTML export. [folder] is the folder path
/// joined with '/' ('' = root). Independent of state.dart's Bookmark, which
/// pulls in Flutter; the coordinator maps title/url across.
class ImportedBookmark {
  const ImportedBookmark({
    required this.title,
    required this.url,
    this.folder = '',
    this.addedDate,
  });
  final String title;
  final String url;
  final String folder;
  final int? addedDate; // epoch seconds from ADD_DATE, if present

  @override
  bool operator ==(Object other) =>
      other is ImportedBookmark &&
      other.title == title &&
      other.url == url &&
      other.folder == folder &&
      other.addedDate == addedDate;

  @override
  int get hashCode => Object.hash(title, url, folder, addedDate);

  @override
  String toString() => 'ImportedBookmark($title, $url, folder: $folder)';
}

const _blockedBookmarkSchemes = {
  'javascript',
  'data',
  'about',
  'place',
  'blob',
  'vbscript',
};

String _cleanHtmlText(String raw) =>
    decodeXmlEntities(raw.replaceAll(RegExp(r'<[^>]+>'), ' '))
        .replaceAll('&nbsp;', ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();

/// Parse a Netscape Bookmark HTML export (Chrome/Firefox "export bookmarks").
/// Extracts title/url/folder path, decodes HTML entities, and skips empty,
/// `javascript:` and other non-navigable URLs.
List<ImportedBookmark> parseNetscapeBookmarks(
  String html, {
  bool dedupe = false,
}) {
  final out = <ImportedBookmark>[];
  final seen = <String>{};
  final folderStack = <String>[];
  String? pendingFolder; // last <H3>, pushed by the next <DL>

  final token = RegExp(
    r'<h3\b[^>]*>(.*?)</h3>'
    r'|<a\b([^>]*)>(.*?)</a>'
    r'|<dl\b[^>]*>'
    r'|</dl\s*>',
    caseSensitive: false,
    dotAll: true,
  );
  final hrefAttr = RegExp(
    r'''href\s*=\s*(?:"([^"]*)"|'([^']*)')''',
    caseSensitive: false,
  );
  final addDateAttr = RegExp(
    r'''add_date\s*=\s*(?:"(\d+)"|'(\d+)')''',
    caseSensitive: false,
  );

  for (final m in token.allMatches(html)) {
    final text = m.group(0)!;
    final lower = text.toLowerCase();
    if (lower.startsWith('<h3')) {
      pendingFolder = _cleanHtmlText(m.group(1) ?? '');
    } else if (lower.startsWith('<dl')) {
      folderStack.add(pendingFolder ?? '');
      pendingFolder = null;
    } else if (lower.startsWith('</dl')) {
      if (folderStack.isNotEmpty) folderStack.removeLast();
      pendingFolder = null;
    } else {
      // <a ...>title</a>
      final attrs = m.group(2) ?? '';
      final hrefMatch = hrefAttr.firstMatch(attrs);
      final rawHref = hrefMatch?.group(1) ?? hrefMatch?.group(2) ?? '';
      final url = decodeXmlEntities(rawHref).trim();
      if (url.isEmpty) continue;
      final scheme = Uri.tryParse(url)?.scheme.toLowerCase() ?? '';
      if (_blockedBookmarkSchemes.contains(scheme)) continue;
      if (dedupe && !seen.add(url)) continue;
      final title = _cleanHtmlText(m.group(3) ?? '');
      final dateMatch = addDateAttr.firstMatch(attrs);
      final folder = folderStack.where((f) => f.isNotEmpty).join('/');
      out.add(
        ImportedBookmark(
          title: title.isEmpty ? url : title,
          url: url,
          folder: folder,
          addedDate: int.tryParse(
            dateMatch?.group(1) ?? dateMatch?.group(2) ?? '',
          ),
        ),
      );
    }
  }
  return out;
}

// ------------------------------------------------------- password import ---

/// One imported login. Dummy data only in tests; never log these.
class ImportedCredential {
  const ImportedCredential({
    required this.url,
    required this.username,
    required this.password,
    this.name = '',
    this.note = '',
  });
  final String name;
  final String url;
  final String username;
  final String password;
  final String note;

  @override
  bool operator ==(Object other) =>
      other is ImportedCredential &&
      other.name == name &&
      other.url == url &&
      other.username == username &&
      other.password == password &&
      other.note == note;

  @override
  int get hashCode => Object.hash(name, url, username, password, note);

  @override
  String toString() => 'ImportedCredential($name, $url, $username, ***)';
}

enum PasswordImportFormat { chromeCsv, firefoxCsv, genericCsv, json, unknown }

class PasswordImportResult {
  const PasswordImportResult({
    required this.format,
    required this.credentials,
    this.skipped = 0,
  });
  final PasswordImportFormat format;
  final List<ImportedCredential> credentials;
  final int skipped; // rows/entries dropped as empty or incomplete
}

/// RFC-4180-style CSV: quoted fields may contain commas, quotes ("") and
/// newlines; CRLF and LF both end rows; a leading BOM is stripped.
List<List<String>> parseCsv(String input) {
  final s = input.startsWith('\uFEFF') ? input.substring(1) : input;
  final rows = <List<String>>[];
  var row = <String>[];
  final field = StringBuffer();
  var inQuotes = false;
  var atFieldStart = true;
  var pending = false; // any content seen for the current row

  void endField() {
    row.add(field.toString());
    field.clear();
    atFieldStart = true;
  }

  void endRow() {
    endField();
    rows.add(row);
    row = <String>[];
    pending = false;
  }

  var i = 0;
  while (i < s.length) {
    final c = s[i];
    if (inQuotes) {
      if (c == '"') {
        if (i + 1 < s.length && s[i + 1] == '"') {
          field.write('"');
          i += 2;
        } else {
          inQuotes = false;
          i++;
        }
      } else {
        field.write(c);
        i++;
      }
      continue;
    }
    pending = true;
    if (c == '"' && atFieldStart) {
      inQuotes = true;
      atFieldStart = false;
      i++;
    } else if (c == ',') {
      endField();
      i++;
    } else if (c == '\n' || c == '\r') {
      endRow();
      if (c == '\r' && i + 1 < s.length && s[i + 1] == '\n') i++;
      i++;
    } else {
      field.write(c);
      atFieldStart = false;
      i++;
    }
  }
  if (pending || field.isNotEmpty || row.isNotEmpty) endRow();
  // Drop trailing fully-empty rows (final newline artefacts).
  while (rows.isNotEmpty && rows.last.every((f) => f.trim().isEmpty)) {
    rows.removeLast();
  }
  return rows;
}

String _normHeader(String h) =>
    h.trim().toLowerCase().replaceAll(RegExp(r'[\s_\-]'), '');

const _columnAliases = <String, List<String>>{
  'name': ['name', 'title', 'sitename'],
  'url': ['url', 'uri', 'website', 'site', 'origin', 'loginuri'],
  'username': ['username', 'user', 'login', 'email', 'account'],
  'password': ['password', 'pass', 'passwd'],
  'note': ['note', 'notes', 'comment', 'comments'],
};

String _hostLabel(String url) {
  final host = Uri.tryParse(url)?.host ?? '';
  return host.isNotEmpty ? host : url;
}

/// Auto-detect and parse a password export: Chrome CSV
/// (name,url,username,password,note), Firefox CSV
/// (url,username,password,httpRealm,...), generic header CSV, headerless
/// url,username,password rows, or JSON (list of objects, optionally wrapped
/// in {items|passwords|logins|credentials: [...]}).
/// Throws [FormatException] on unrecognisable input.
PasswordImportResult parsePasswordImport(String content) {
  final trimmed =
      (content.startsWith('\uFEFF') ? content.substring(1) : content).trim();
  if (trimmed.isEmpty) {
    return const PasswordImportResult(
      format: PasswordImportFormat.unknown,
      credentials: [],
    );
  }
  if (trimmed.startsWith('[') || trimmed.startsWith('{')) {
    return _parsePasswordJson(trimmed);
  }
  return _parsePasswordCsv(content);
}

PasswordImportResult _parsePasswordCsv(String content) {
  final rows = parseCsv(content);
  if (rows.isEmpty) {
    return const PasswordImportResult(
      format: PasswordImportFormat.unknown,
      credentials: [],
    );
  }
  final header = rows.first.map(_normHeader).toList();
  final hasHeader = header.contains('password') || header.contains('username');

  final col = <String, int>{};
  var format = PasswordImportFormat.genericCsv;
  var firstDataRow = 0;
  if (hasHeader) {
    firstDataRow = 1;
    for (final entry in _columnAliases.entries) {
      for (final alias in entry.value) {
        final idx = header.indexOf(alias);
        if (idx >= 0) {
          col[entry.key] = idx;
          break;
        }
      }
    }
    if (header.contains('httprealm') ||
        header.contains('formactionorigin') ||
        header.contains('guid')) {
      format = PasswordImportFormat.firefoxCsv;
    } else if (col.containsKey('name')) {
      format = PasswordImportFormat.chromeCsv;
    }
  } else {
    // Headerless: assume url,username,password[,name[,note]].
    if (rows.first.length < 3) {
      throw const FormatException('unrecognised password CSV format');
    }
    col.addAll({'url': 0, 'username': 1, 'password': 2, 'name': 3, 'note': 4});
  }
  if (!col.containsKey('url') || !col.containsKey('password')) {
    throw const FormatException('unrecognised password CSV header');
  }

  String cell(List<String> r, String key) {
    final idx = col[key];
    if (idx == null || idx >= r.length) return '';
    return r[idx].trim();
  }

  final out = <ImportedCredential>[];
  var skipped = 0;
  for (var i = firstDataRow; i < rows.length; i++) {
    final r = rows[i];
    if (r.every((f) => f.trim().isEmpty)) {
      skipped++;
      continue;
    }
    final url = cell(r, 'url');
    final username = cell(r, 'username');
    final password = cell(r, 'password');
    if (url.isEmpty || (username.isEmpty && password.isEmpty)) {
      skipped++;
      continue;
    }
    final name = cell(r, 'name');
    out.add(
      ImportedCredential(
        name: name.isEmpty ? _hostLabel(url) : name,
        url: url,
        username: username,
        password: password,
        note: cell(r, 'note'),
      ),
    );
  }
  return PasswordImportResult(
    format: format,
    credentials: out,
    skipped: skipped,
  );
}

PasswordImportResult _parsePasswordJson(String content) {
  final Object? decoded;
  try {
    decoded = jsonDecode(content);
  } catch (_) {
    throw const FormatException('invalid password JSON');
  }
  List<dynamic>? list;
  if (decoded is List) {
    list = decoded;
  } else if (decoded is Map) {
    for (final key in ['items', 'passwords', 'logins', 'credentials']) {
      if (decoded[key] is List) {
        list = decoded[key] as List;
        break;
      }
    }
  }
  if (list == null) {
    throw const FormatException('unrecognised password JSON shape');
  }
  String pick(Map<dynamic, dynamic> m, List<String> keys) {
    for (final k in keys) {
      final v = m[k];
      if (v != null && v.toString().trim().isNotEmpty) {
        return v.toString().trim();
      }
    }
    return '';
  }

  final out = <ImportedCredential>[];
  var skipped = 0;
  for (final entry in list) {
    if (entry is! Map) {
      skipped++;
      continue;
    }
    final url = pick(entry, _columnAliases['url']!);
    final username = pick(entry, _columnAliases['username']!);
    final password = pick(entry, _columnAliases['password']!);
    if (url.isEmpty || (username.isEmpty && password.isEmpty)) {
      skipped++;
      continue;
    }
    final name = pick(entry, _columnAliases['name']!);
    out.add(
      ImportedCredential(
        name: name.isEmpty ? _hostLabel(url) : name,
        url: url,
        username: username,
        password: password,
        note: pick(entry, _columnAliases['note']!),
      ),
    );
  }
  return PasswordImportResult(
    format: PasswordImportFormat.json,
    credentials: out,
    skipped: skipped,
  );
}

// -------------------------------------------------------- media detection --

enum MediaKind { video, audio, streamManifest }

class MediaCandidate {
  const MediaCandidate({
    required this.url,
    required this.kind,
    required this.extension,
    required this.downloadable,
    required this.reason,
  });
  final String url;
  final MediaKind kind;
  final String extension; // lowercase, no dot
  final bool downloadable; // false for HLS/DASH manifests
  final String reason; // 'direct-file' | 'stream-manifest'

  @override
  String toString() =>
      'MediaCandidate($url, $kind, downloadable: $downloadable)';
}

const _videoExts = {'mp4', 'webm', 'mov', 'm4v', 'mkv'};
const _audioExts = {'mp3', 'm4a', 'ogg', 'oga', 'opus', 'wav', 'flac', 'aac'};
const _manifestExts = {'m3u8', 'mpd'}; // HLS / DASH

/// Classify one candidate URL. Returns null for blob:/data:/other
/// non-downloadable schemes and for URLs with no known media extension.
/// HLS (.m3u8) and DASH (.mpd) manifests are returned flagged
/// `downloadable: false` — they are playlists, not direct files.
MediaCandidate? classifyMediaUrl(String rawUrl) {
  final url = rawUrl.trim();
  if (url.isEmpty) return null;
  final uri = Uri.tryParse(url);
  if (uri == null) return null;
  final scheme = uri.scheme.toLowerCase();
  if (scheme.isNotEmpty && scheme != 'http' && scheme != 'https') {
    return null; // blob:, data:, javascript:, file:, ...
  }
  final path = uri.path;
  final lastSegment = path.split('/').last;
  final dot = lastSegment.lastIndexOf('.');
  if (dot <= 0 || dot == lastSegment.length - 1) return null;
  final ext = lastSegment.substring(dot + 1).toLowerCase();
  if (_manifestExts.contains(ext)) {
    return MediaCandidate(
      url: url,
      kind: MediaKind.streamManifest,
      extension: ext,
      downloadable: false,
      reason: 'stream-manifest',
    );
  }
  if (_videoExts.contains(ext)) {
    return MediaCandidate(
      url: url,
      kind: MediaKind.video,
      extension: ext,
      downloadable: true,
      reason: 'direct-file',
    );
  }
  if (_audioExts.contains(ext)) {
    return MediaCandidate(
      url: url,
      kind: MediaKind.audio,
      extension: ext,
      downloadable: true,
      reason: 'direct-file',
    );
  }
  return null;
}

/// Filter/dedupe a candidate list (order preserved). Manifests are kept,
/// flagged non-downloadable, unless [includeManifests] is false.
List<MediaCandidate> detectDownloadableMedia(
  Iterable<String> urls, {
  bool includeManifests = true,
}) {
  final out = <MediaCandidate>[];
  final seen = <String>{};
  for (final raw in urls) {
    final c = classifyMediaUrl(raw);
    if (c == null) continue;
    if (!includeManifests && !c.downloadable) continue;
    if (!seen.add(c.url)) continue;
    out.add(c);
  }
  return out;
}

/// Same, for engine media items shaped like {'url': ..., 'src': ...} maps.
List<MediaCandidate> detectDownloadableMediaFromMaps(
  Iterable<Map<String, dynamic>> items, {
  bool includeManifests = true,
}) {
  return detectDownloadableMedia(
    items.map((m) => (m['url'] ?? m['src'] ?? '').toString()),
    includeManifests: includeManifests,
  );
}

// ------------------------------------------------------------ data saver ---

enum DataSaverMode { off, lite, strict }

DataSaverMode dataSaverModeFromString(String? s) => switch (s?.toLowerCase()) {
  'lite' => DataSaverMode.lite,
  'strict' => DataSaverMode.strict,
  _ => DataSaverMode.off,
};

enum ResourceKind { image, video, audio, font, script, style, other }

enum DataSaverAction { allow, defer, block }

class DataSaverDecision {
  const DataSaverDecision({
    required this.action,
    required this.estimatedSavedBytes,
    required this.reason,
  });
  final DataSaverAction action;
  final int estimatedSavedBytes; // estimate, label as such in UI
  final String reason;
}

/// Fallback size estimates when the real size is unknown.
const Map<ResourceKind, int> kDefaultResourceBytes = {
  ResourceKind.image: 120 * 1024,
  ResourceKind.video: 3 * 1024 * 1024,
  ResourceKind.audio: 900 * 1024,
  ResourceKind.font: 60 * 1024,
  ResourceKind.script: 80 * 1024,
  ResourceKind.style: 30 * 1024,
  ResourceKind.other: 50 * 1024,
};

const int kLiteImageThresholdBytes = 250 * 1024;
const int kStrictFontThresholdBytes = 40 * 1024;
const int kStrictOtherThresholdBytes = 500 * 1024;

/// Decide whether a resource loads now, is deferred (tap-to-load
/// placeholder), or is blocked, under a data-saver [mode].
/// User-initiated loads and unmetered connections always allow.
DataSaverDecision dataSaverDecision({
  required DataSaverMode mode,
  required ResourceKind kind,
  int? approxBytes,
  bool userInitiated = false,
  bool metered = true,
}) {
  DataSaverDecision allow(String reason) => DataSaverDecision(
    action: DataSaverAction.allow,
    estimatedSavedBytes: 0,
    reason: reason,
  );
  DataSaverDecision hold(DataSaverAction action, String reason) =>
      DataSaverDecision(
        action: action,
        estimatedSavedBytes: approxBytes ?? kDefaultResourceBytes[kind]!,
        reason: reason,
      );

  if (mode == DataSaverMode.off) return allow('data-saver-off');
  if (userInitiated) return allow('user-initiated');
  if (!metered) return allow('unmetered-connection');

  if (mode == DataSaverMode.lite) {
    switch (kind) {
      case ResourceKind.image:
        if (approxBytes != null && approxBytes > kLiteImageThresholdBytes) {
          return hold(DataSaverAction.defer, 'lite-large-image');
        }
        return allow('lite-small-image');
      case ResourceKind.video:
      case ResourceKind.audio:
        return hold(DataSaverAction.defer, 'lite-media-autoplay');
      default:
        return allow('lite-essential');
    }
  }
  // strict
  switch (kind) {
    case ResourceKind.image:
      return hold(DataSaverAction.defer, 'strict-image');
    case ResourceKind.video:
    case ResourceKind.audio:
      return hold(DataSaverAction.block, 'strict-media');
    case ResourceKind.font:
      if (approxBytes == null || approxBytes > kStrictFontThresholdBytes) {
        return hold(DataSaverAction.block, 'strict-font');
      }
      return allow('strict-small-font');
    case ResourceKind.other:
      if (approxBytes != null && approxBytes > kStrictOtherThresholdBytes) {
        return hold(DataSaverAction.block, 'strict-large-other');
      }
      return allow('strict-other');
    case ResourceKind.script:
    case ResourceKind.style:
      return allow('strict-essential');
  }
}

/// Sum of estimated savings across decisions.
int estimateSavedBytes(Iterable<DataSaverDecision> decisions) =>
    decisions.fold(0, (sum, d) => sum + d.estimatedSavedBytes);

// -------------------------------------------------------- session snapshot -

const int kSessionSnapshotVersion = 1;

class SessionTab {
  const SessionTab({
    required this.url,
    this.title = '',
    this.private = false,
    this.container,
    this.group,
  });
  final String url;
  final String title;
  final bool private;
  final String? container;
  final String? group;

  Map<String, dynamic> toJson() => {
    'url': url,
    'title': title,
    'private': private,
    'container': container,
    'group': group,
  };

  factory SessionTab.fromJson(Map<String, dynamic> j) => SessionTab(
    url: j['url']?.toString() ?? '',
    title: j['title']?.toString() ?? '',
    private: j['private'] == true,
    container: j['container']?.toString(),
    group: j['group']?.toString(),
  );

  @override
  bool operator ==(Object other) =>
      other is SessionTab &&
      other.url == url &&
      other.title == title &&
      other.private == private &&
      other.container == container &&
      other.group == group;

  @override
  int get hashCode => Object.hash(url, title, private, container, group);
}

class SessionSnapshot {
  const SessionSnapshot({
    required this.tabs,
    required this.activeIndex, // -1 when there are no tabs
    required this.version,
    this.savedAtMs,
  });
  final List<SessionTab> tabs;
  final int activeIndex;
  final int version;
  final int? savedAtMs;
}

/// Encode tabs + active index as versioned JSON. Blank tabs are dropped.
String encodeSessionSnapshot(
  List<SessionTab> tabs,
  int activeIndex, {
  int? savedAtMs,
}) {
  final kept = <SessionTab>[];
  var newActive = -1;
  for (var i = 0; i < tabs.length; i++) {
    if (tabs[i].url.trim().isEmpty || tabs[i].url == 'about:blank') continue;
    if (i == activeIndex) newActive = kept.length;
    kept.add(tabs[i]);
  }
  if (kept.isNotEmpty && newActive < 0) {
    newActive = activeIndex.clamp(0, kept.length - 1);
  }
  return jsonEncode({
    'app': 'netline-session',
    'version': kSessionSnapshotVersion,
    'savedAt': savedAtMs ?? DateTime.now().millisecondsSinceEpoch,
    'activeIndex': newActive,
    'tabs': kept.map((t) => t.toJson()).toList(),
  });
}

/// Decode a snapshot. Private tabs are dropped unless [includePrivate];
/// the active index is remapped to the nearest surviving tab.
/// Throws [FormatException] on bad JSON or a newer snapshot version.
SessionSnapshot decodeSessionSnapshot(
  String encoded, {
  bool includePrivate = false,
}) {
  final Object? decoded;
  try {
    decoded = jsonDecode(encoded);
  } catch (_) {
    throw const FormatException('not a Netline session snapshot');
  }
  if (decoded is! Map || decoded['tabs'] is! List) {
    throw const FormatException('not a Netline session snapshot');
  }
  final version = (decoded['version'] as num?)?.toInt() ?? 1;
  if (version > kSessionSnapshotVersion) {
    throw FormatException('unsupported session version $version');
  }
  final rawTabs = (decoded['tabs'] as List)
      .whereType<Map>()
      .map((m) => SessionTab.fromJson(m.map((k, v) => MapEntry('$k', v))))
      .where((t) => t.url.trim().isNotEmpty)
      .toList();
  final rawActive = (decoded['activeIndex'] as num?)?.toInt() ?? 0;

  final kept = <SessionTab>[];
  var newActive = -1;
  for (var i = 0; i < rawTabs.length; i++) {
    if (rawTabs[i].private && !includePrivate) continue;
    if (i <= rawActive) newActive = kept.length; // nearest at-or-before
    kept.add(rawTabs[i]);
  }
  if (kept.isNotEmpty && newActive < 0) newActive = 0;
  if (kept.isEmpty) newActive = -1;
  return SessionSnapshot(
    tabs: kept,
    activeIndex: newActive,
    version: version,
    savedAtMs: (decoded['savedAt'] as num?)?.toInt(),
  );
}

// --------------------------------------------------------- tab payload -----

/// Encrypted "send tab to another device" payload.
/// Wire format: `netline-tab:` + base64url(version(1) | iterations(4 BE) |
/// salt(16) | iv(12) | AES-GCM ciphertext+tag). Key = PBKDF2-HMAC-SHA256
/// over the normalised pairing code (uppercased, spaces/dashes stripped).
const String kTabPayloadPrefix = 'netline-tab:';
const int kTabPayloadIterations = 120000;

class TabPayload {
  const TabPayload({required this.url, required this.title, required this.ts});
  final String url;
  final String title;
  final int ts; // epoch ms

  @override
  bool operator ==(Object other) =>
      other is TabPayload &&
      other.url == url &&
      other.title == title &&
      other.ts == ts;

  @override
  int get hashCode => Object.hash(url, title, ts);
}

String _normalisePairingCode(String code) =>
    code.replaceAll(RegExp(r'[\s\-]'), '').toUpperCase();

Uint8List _tabKey(String pairingCode, Uint8List salt, int iterations) {
  final derivator = PBKDF2KeyDerivator(HMac(SHA256Digest(), 64));
  derivator.init(Pbkdf2Parameters(salt, iterations, 32));
  return derivator.process(
    Uint8List.fromList(utf8.encode(_normalisePairingCode(pairingCode))),
  );
}

Uint8List _aesGcm(bool encrypt, Uint8List key, Uint8List iv, Uint8List input) {
  final cipher = GCMBlockCipher(AESEngine());
  cipher.init(
    encrypt,
    AEADParameters(KeyParameter(key), 128, iv, Uint8List(0)),
  );
  final out = Uint8List(input.length + 16);
  var len = cipher.processBytes(input, 0, input.length, out, 0);
  len += cipher.doFinal(out, len);
  return Uint8List.sublistView(out, 0, len);
}

/// Encrypt {url, title, ts} for copy/QR transfer under a short pairing code.
String encodeTabPayload({
  required String url,
  required String title,
  required String pairingCode,
  int? tsMs,
  int iterations = kTabPayloadIterations,
}) {
  if (url.trim().isEmpty) throw ArgumentError('url must not be empty');
  if (_normalisePairingCode(pairingCode).isEmpty) {
    throw ArgumentError('pairing code must not be empty');
  }
  final rnd = Random.secure();
  final salt = Uint8List.fromList(List.generate(16, (_) => rnd.nextInt(256)));
  final iv = Uint8List.fromList(List.generate(12, (_) => rnd.nextInt(256)));
  final plain = utf8.encode(
    jsonEncode({
      'url': url,
      'title': title,
      'ts': tsMs ?? DateTime.now().millisecondsSinceEpoch,
    }),
  );
  final cipher = _aesGcm(
    true,
    _tabKey(pairingCode, salt, iterations),
    iv,
    Uint8List.fromList(plain),
  );
  final bytes = BytesBuilder()
    ..addByte(1) // format version
    ..add((ByteData(4)..setUint32(0, iterations)).buffer.asUint8List())
    ..add(salt)
    ..add(iv)
    ..add(cipher);
  return '$kTabPayloadPrefix${base64UrlEncode(bytes.toBytes()).replaceAll('=', '')}';
}

/// Decrypt a payload from [encodeTabPayload].
/// Throws [FormatException] with a clear message on a wrong pairing code,
/// tampering, or a malformed payload.
TabPayload decodeTabPayload(String payload, String pairingCode) {
  final trimmed = payload.trim();
  if (!trimmed.startsWith(kTabPayloadPrefix)) {
    throw const FormatException('not a Netline tab payload');
  }
  if (_normalisePairingCode(pairingCode).isEmpty) {
    throw const FormatException('pairing code must not be empty');
  }
  final Uint8List bytes;
  try {
    var body = trimmed.substring(kTabPayloadPrefix.length);
    while (body.length % 4 != 0) {
      body += '=';
    }
    bytes = base64Url.decode(body);
  } catch (_) {
    throw const FormatException('corrupted tab payload');
  }
  // version(1) + iterations(4) + salt(16) + iv(12) + tag(16) minimum.
  if (bytes.length < 1 + 4 + 16 + 12 + 16 || bytes[0] != 1) {
    throw const FormatException('corrupted tab payload');
  }
  final iterations = ByteData.sublistView(bytes, 1, 5).getUint32(0);
  if (iterations < 1 || iterations > 2000000) {
    throw const FormatException('corrupted tab payload');
  }
  final salt = Uint8List.sublistView(bytes, 5, 21);
  final iv = Uint8List.sublistView(bytes, 21, 33);
  final cipher = Uint8List.sublistView(bytes, 33);
  final Uint8List plain;
  try {
    plain = _aesGcm(false, _tabKey(pairingCode, salt, iterations), iv, cipher);
  } catch (_) {
    throw const FormatException('wrong pairing code or corrupted payload');
  }
  try {
    final decoded = jsonDecode(utf8.decode(plain));
    if (decoded is! Map || decoded['url'] == null) {
      throw const FormatException('corrupted tab payload');
    }
    return TabPayload(
      url: decoded['url'].toString(),
      title: decoded['title']?.toString() ?? '',
      ts: (decoded['ts'] as num?)?.toInt() ?? 0,
    );
  } on FormatException {
    rethrow;
  } catch (_) {
    throw const FormatException('corrupted tab payload');
  }
}

// --------------------------------------------------------- AI failover -----

enum QuotaState { ok, low, exhausted, unknown }

class AiProvider {
  const AiProvider({
    required this.name,
    required this.model,
    this.hasKey = false,
    this.quota = QuotaState.unknown,
  });
  final String name;
  final String model;
  final bool hasKey;
  final QuotaState quota;

  bool get usable => hasKey && quota != QuotaState.exhausted;

  AiProvider copyWith({bool? hasKey, QuotaState? quota, String? model}) =>
      AiProvider(
        name: name,
        model: model ?? this.model,
        hasKey: hasKey ?? this.hasKey,
        quota: quota ?? this.quota,
      );

  @override
  String toString() => 'AiProvider($name, $model, hasKey: $hasKey, $quota)';
}

/// Next provider to try, in list (preference) order: providers with quota
/// `ok` first, then `low`/`unknown`. Skips keyless, exhausted and
/// [excludeName] (the one that just failed). Null when none is usable.
AiProvider? nextAvailableProvider(
  List<AiProvider> providers, {
  String? excludeName,
}) {
  final candidates = providers
      .where((p) => p.usable && p.name != excludeName)
      .toList();
  for (final p in candidates) {
    if (p.quota == QuotaState.ok) return p;
  }
  return candidates.isEmpty ? null : candidates.first;
}

/// Copy of [providers] with [name] marked quota-exhausted.
List<AiProvider> markProviderExhausted(
  List<AiProvider> providers,
  String name,
) => providers
    .map((p) => p.name == name ? p.copyWith(quota: QuotaState.exhausted) : p)
    .toList();

enum AiErrorDecision { switchProvider, retrySame, stop }

class AiErrorClassification {
  const AiErrorClassification({
    required this.decision,
    required this.reason,
    this.retryAfterSeconds,
  });
  final AiErrorDecision decision;
  final String reason; // stable code for UI translation
  final int? retryAfterSeconds;
}

/// Classify an AI provider HTTP error:
/// 429/402 → switch provider (quota/rate limit); 401/403 → switch if a
/// fallback exists, else stop (fix the key); 408/5xx → retry same;
/// other 4xx → stop (bad request/model). [retryAfterSeconds] is passed
/// through for backoff when retrying or switching.
AiErrorClassification classifyAiHttpError(
  int statusCode, {
  int? retryAfterSeconds,
  bool hasFallback = false,
}) {
  AiErrorClassification make(AiErrorDecision d, String reason) =>
      AiErrorClassification(
        decision: d,
        reason: reason,
        retryAfterSeconds: retryAfterSeconds,
      );
  if (statusCode == 429) {
    return make(AiErrorDecision.switchProvider, 'rate-limited');
  }
  if (statusCode == 402) {
    return make(AiErrorDecision.switchProvider, 'quota-exhausted');
  }
  if (statusCode == 401 || statusCode == 403) {
    return hasFallback
        ? make(AiErrorDecision.switchProvider, 'auth-error')
        : make(AiErrorDecision.stop, 'auth-error');
  }
  if (statusCode == 408 || (statusCode >= 500 && statusCode <= 599)) {
    return make(AiErrorDecision.retrySame, 'transient-server-error');
  }
  if (statusCode >= 400 && statusCode <= 499) {
    return make(AiErrorDecision.stop, 'bad-request');
  }
  return make(AiErrorDecision.stop, 'unexpected-status');
}

// ------------------------------------------------------------ QR payload ---

enum QrPayloadKind { url, vpnConfig, tabPayload, text }

class QrPayload {
  const QrPayload({required this.kind, required this.value, this.vpnScheme});
  final QrPayloadKind kind;
  final String value; // normalised (https:// added for bare domains)
  final String? vpnScheme; // vmess | vless | trojan | ss, when vpnConfig
}

const _vpnSchemes = ['vmess://', 'vless://', 'trojan://', 'ss://'];

/// Classify scanned QR text: Netline tab payload, VPN share link
/// (vmess/vless/trojan/ss), http(s) or bare-domain URL, or plain text.
QrPayload classifyQrPayload(String raw) {
  final text = raw.trim();
  if (text.isEmpty) {
    return const QrPayload(kind: QrPayloadKind.text, value: '');
  }
  if (text.startsWith(kTabPayloadPrefix)) {
    return QrPayload(kind: QrPayloadKind.tabPayload, value: text);
  }
  final lower = text.toLowerCase();
  for (final scheme in _vpnSchemes) {
    if (lower.startsWith(scheme)) {
      return QrPayload(
        kind: QrPayloadKind.vpnConfig,
        value: text,
        vpnScheme: scheme.substring(0, scheme.length - 3),
      );
    }
  }
  if (!text.contains(RegExp(r'\s'))) {
    if (lower.startsWith('http://') || lower.startsWith('https://')) {
      final host = Uri.tryParse(text)?.host ?? '';
      if (host.isNotEmpty) {
        return QrPayload(kind: QrPayloadKind.url, value: text);
      }
    } else if (RegExp(
      r'^(www\.)?[a-zA-Z0-9\-]+(\.[a-zA-Z0-9\-]+)+'
      r'([/?#]\S*)?$',
    ).hasMatch(text)) {
      return QrPayload(kind: QrPayloadKind.url, value: 'https://$text');
    }
  }
  return QrPayload(kind: QrPayloadKind.text, value: text);
}

// -------------------------------------------------------------- autoplay ---

class AutoplayDecision {
  const AutoplayDecision({required this.allowed, required this.source});
  final bool allowed;
  final String source; // 'site' | 'parent-site' | 'global'
}

String _hostFromUrlOrHost(String input) {
  var s = input.trim().toLowerCase();
  if (s.contains('://')) s = Uri.tryParse(s)?.host ?? s;
  s = s.split('/').first.split('?').first;
  if (s.contains(':')) s = s.split(':').first; // strip port
  return s;
}

/// Per-site autoplay rule wins over the global default; a rule for a parent
/// domain applies to subdomains (exact match beats parent match).
AutoplayDecision autoplayDecision({
  required String urlOrHost,
  required bool globalDefault,
  Map<String, bool> siteRules = const {},
}) {
  final host = _hostFromUrlOrHost(urlOrHost);
  final rules = {
    for (final e in siteRules.entries) _hostFromUrlOrHost(e.key): e.value,
  };
  var candidate = host;
  var exact = true;
  while (candidate.contains('.')) {
    final rule = rules[candidate];
    if (rule != null) {
      return AutoplayDecision(
        allowed: rule,
        source: exact ? 'site' : 'parent-site',
      );
    }
    candidate = candidate.substring(candidate.indexOf('.') + 1);
    exact = false;
  }
  return AutoplayDecision(allowed: globalDefault, source: 'global');
}

bool autoplayAllowed({
  required String urlOrHost,
  required bool globalDefault,
  Map<String, bool> siteRules = const {},
}) => autoplayDecision(
  urlOrHost: urlOrHost,
  globalDefault: globalDefault,
  siteRules: siteRules,
).allowed;

// ---------------------------------------------------------- offline pages --

class OfflinePage {
  const OfflinePage({
    required this.url,
    required this.title,
    required this.path,
    required this.sizeBytes,
    required this.savedAtMs,
  });
  final String url;
  final String title;
  final String path; // local file path of the saved copy
  final int sizeBytes;
  final int savedAtMs; // epoch ms

  Map<String, dynamic> toJson() => {
    'url': url,
    'title': title,
    'path': path,
    'sizeBytes': sizeBytes,
    'savedAt': savedAtMs,
  };

  factory OfflinePage.fromJson(Map<String, dynamic> j) => OfflinePage(
    url: j['url']?.toString() ?? '',
    title: j['title']?.toString() ?? '',
    path: j['path']?.toString() ?? '',
    sizeBytes: (j['sizeBytes'] as num?)?.toInt() ?? 0,
    savedAtMs: (j['savedAt'] as num?)?.toInt() ?? 0,
  );

  @override
  bool operator ==(Object other) =>
      other is OfflinePage &&
      other.url == url &&
      other.title == title &&
      other.path == path &&
      other.sizeBytes == sizeBytes &&
      other.savedAtMs == savedAtMs;

  @override
  int get hashCode => Object.hash(url, title, path, sizeBytes, savedAtMs);
}

/// Encode the offline-page list as versioned JSON.
String encodeOfflinePages(List<OfflinePage> pages) => jsonEncode({
  'app': 'netline-offline',
  'version': 1,
  'pages': pages.map((p) => p.toJson()).toList(),
});

/// Decode [encodeOfflinePages] output (a bare JSON list is also accepted).
/// Malformed entries are skipped; empty input decodes to an empty list.
/// Throws [FormatException] on non-JSON input.
List<OfflinePage> decodeOfflinePages(String encoded) {
  if (encoded.trim().isEmpty) return const [];
  final Object? decoded;
  try {
    decoded = jsonDecode(encoded);
  } catch (_) {
    throw const FormatException('not a Netline offline-page list');
  }
  final List<dynamic> list;
  if (decoded is List) {
    list = decoded;
  } else if (decoded is Map && decoded['pages'] is List) {
    list = decoded['pages'] as List;
  } else {
    throw const FormatException('not a Netline offline-page list');
  }
  return list
      .whereType<Map>()
      .map((m) => OfflinePage.fromJson(m.map((k, v) => MapEntry('$k', v))))
      .where((p) => p.url.isNotEmpty && p.path.isNotEmpty)
      .toList();
}

int totalOfflineBytes(List<OfflinePage> pages) =>
    pages.fold(0, (sum, p) => sum + p.sizeBytes);
