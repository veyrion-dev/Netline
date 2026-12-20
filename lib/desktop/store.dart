// Desktop persistence: plain JSON files under XDG dirs (no plugin needed,
// works identically in the AppImage). Passwords and VPN credentials are
// NOT here — see vault.dart (encrypted) and vpn.dart (0600 file).
import 'dart:convert';
import 'dart:io';

Directory netlineDataDir() {
  final xdg = Platform.environment['XDG_DATA_HOME'];
  final home = Platform.environment['HOME'] ?? '.';
  final base = (xdg != null && xdg.isNotEmpty) ? xdg : '$home/.local/share';
  final dir = Directory('$base/netline');
  if (!dir.existsSync()) dir.createSync(recursive: true);
  return dir;
}

File dataFile(String name) => File('${netlineDataDir().path}/$name');

Future<dynamic> readJsonFile(String name) async {
  try {
    final f = dataFile(name);
    if (!await f.exists()) return null;
    return jsonDecode(await f.readAsString());
  } catch (_) {
    return null;
  }
}

Future<void> writeJsonFile(String name, Object value,
    {bool private = false}) async {
  final f = dataFile(name);
  final tmp = File('${f.path}.tmp');
  await tmp.writeAsString(jsonEncode(value), flush: true);
  if (private && !Platform.isWindows) {
    await Process.run('chmod', ['600', tmp.path]);
  }
  await tmp.rename(f.path);
}

class Bookmark {
  Bookmark({required this.title, required this.url, this.folder = ''});
  String title;
  String url;
  String folder;
  Map<String, dynamic> toJson() =>
      {'title': title, 'url': url, 'folder': folder};
  static Bookmark fromJson(Map<String, dynamic> m) => Bookmark(
        title: m['title']?.toString() ?? '',
        url: m['url']?.toString() ?? '',
        folder: m['folder']?.toString() ?? '',
      );
}

class HistoryEntry {
  HistoryEntry({required this.title, required this.url, required this.at});
  String title;
  String url;
  int at; // epoch ms
  Map<String, dynamic> toJson() => {'title': title, 'url': url, 'at': at};
  static HistoryEntry fromJson(Map<String, dynamic> m) => HistoryEntry(
        title: m['title']?.toString() ?? '',
        url: m['url']?.toString() ?? '',
        at: (m['at'] as num?)?.toInt() ?? 0,
      );
}

class DesktopSettings {
  String language = 'auto'; // auto | ar | en
  String theme = 'dark'; // dark | light
  String searchEngine = 'duckduckgo';
  bool shieldDefault = true;
  bool verticalTabs = false;
  bool restoreSession = true;
  bool killSwitch = true;
  String dnsId = 'cloudflare';
  int blockedTotal = 0;

  Map<String, dynamic> toJson() => {
        'language': language,
        'theme': theme,
        'searchEngine': searchEngine,
        'shieldDefault': shieldDefault,
        'verticalTabs': verticalTabs,
        'restoreSession': restoreSession,
        'killSwitch': killSwitch,
        'dnsId': dnsId,
        'blockedTotal': blockedTotal,
      };

  static DesktopSettings fromJson(Map<String, dynamic> m) {
    final s = DesktopSettings();
    s.language = m['language']?.toString() ?? s.language;
    s.theme = m['theme']?.toString() ?? s.theme;
    s.searchEngine = m['searchEngine']?.toString() ?? s.searchEngine;
    s.shieldDefault = m['shieldDefault'] != false;
    s.verticalTabs = m['verticalTabs'] == true;
    s.restoreSession = m['restoreSession'] != false;
    s.killSwitch = m['killSwitch'] != false;
    s.dnsId = m['dnsId']?.toString() ?? s.dnsId;
    s.blockedTotal = (m['blockedTotal'] as num?)?.toInt() ?? 0;
    return s;
  }

  /// Resolved UI language: explicit choice, else system locale.
  String get resolvedLang {
    if (language == 'ar' || language == 'en') return language;
    final locale = Platform.localeName.toLowerCase();
    return locale.startsWith('ar') ? 'ar' : 'en';
  }
}
