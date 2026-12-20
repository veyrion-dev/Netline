// User-configured temp-mail provider (Linux/public build).
//
// Ahmed's decision: NO embedded API key, NO shared/ready account, no
// reliance on a bundled service. The feature stays disabled until the
// user enters their own provider base URL + credentials (bearer token
// and/or account email+password) in the UI. Credentials are stored
// encrypted at rest (PBKDF2 + AES-GCM envelope, same crypto as the
// password vault) with a random local key kept in a separate 0600 file —
// that protects the config file on its own; it is not a substitute for
// disk encryption, and the UI guide says so.
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import '../features/logic.dart' show encryptSyncPackage, decryptSyncPackage;
import 'store.dart';

class MailProviderConfig {
  MailProviderConfig({
    this.baseUrl = '',
    this.apiToken = '',
    this.accountEmail = '',
    this.accountPassword = '',
  });
  String baseUrl; // e.g. https://api.mail.tm (user-entered)
  String apiToken; // bearer token / API key (user's own)
  String accountEmail; // optional own account login
  String accountPassword;

  bool get isConfigured =>
      baseUrl.trim().isNotEmpty &&
      (apiToken.trim().isNotEmpty ||
          (accountEmail.trim().isNotEmpty &&
              accountPassword.isNotEmpty));

  String get normalizedBaseUrl {
    var u = baseUrl.trim();
    while (u.endsWith('/')) {
      u = u.substring(0, u.length - 1);
    }
    return u;
  }

  Map<String, dynamic> toJson() => {
        'baseUrl': baseUrl,
        'apiToken': apiToken,
        'accountEmail': accountEmail,
        'accountPassword': accountPassword,
      };
  static MailProviderConfig fromJson(Map<String, dynamic> m) =>
      MailProviderConfig(
        baseUrl: m['baseUrl']?.toString() ?? '',
        apiToken: m['apiToken']?.toString() ?? '',
        accountEmail: m['accountEmail']?.toString() ?? '',
        accountPassword: m['accountPassword']?.toString() ?? '',
      );
}

class MailConfigStore {
  static const _configFile = 'mail_provider.json.enc';
  static const _keyFile = '.mail_provider.key';

  Future<String> _localKey({bool create = false}) async {
    final f = dataFile(_keyFile);
    if (await f.exists()) return (await f.readAsString()).trim();
    if (!create) return '';
    final r = Random.secure();
    final key =
        base64Encode(List.generate(32, (_) => r.nextInt(256)));
    await f.writeAsString(key, flush: true);
    if (!Platform.isWindows) {
      await Process.run('chmod', ['600', f.path]);
    }
    return key;
  }

  Future<MailProviderConfig?> load() async {
    try {
      final f = dataFile(_configFile);
      if (!await f.exists()) return null;
      final key = await _localKey();
      if (key.isEmpty) return null;
      final plain = decryptSyncPackage(await f.readAsString(), key);
      return MailProviderConfig.fromJson(
          Map<String, dynamic>.from(jsonDecode(plain) as Map));
    } catch (_) {
      return null;
    }
  }

  Future<void> save(MailProviderConfig config) async {
    final key = await _localKey(create: true);
    final envelope = encryptSyncPackage(jsonEncode(config.toJson()), key);
    final f = dataFile(_configFile);
    await f.writeAsString(envelope, flush: true);
    if (!Platform.isWindows) {
      await Process.run('chmod', ['600', f.path]);
    }
  }

  Future<void> clear() async {
    for (final name in [_configFile, _keyFile]) {
      final f = dataFile(name);
      if (await f.exists()) await f.delete();
    }
  }
}
