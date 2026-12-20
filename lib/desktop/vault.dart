// Encrypted local password vault. Reuses the Android feature logic
// (PBKDF2-HMAC-SHA256 + AES-GCM envelope from lib/features/logic.dart) —
// the vault file is never plaintext, and the master password is never
// stored. Autofill is manual (user presses Fill) and labelled as such.
import 'dart:convert';
import 'dart:math';

import '../features/logic.dart' show encryptSyncPackage, decryptSyncPackage;
import 'store.dart';

class VaultEntry {
  VaultEntry({
    required this.id,
    required this.site,
    required this.username,
    required this.password,
    this.note = '',
  });
  String id;
  String site; // host or URL
  String username;
  String password;
  String note;

  Map<String, dynamic> toJson() => {
        'id': id,
        'site': site,
        'username': username,
        'password': password,
        'note': note,
      };
  static VaultEntry fromJson(Map<String, dynamic> m) => VaultEntry(
        id: m['id']?.toString() ?? '',
        site: m['site']?.toString() ?? '',
        username: m['username']?.toString() ?? '',
        password: m['password']?.toString() ?? '',
        note: m['note']?.toString() ?? '',
      );

  String get host {
    final uri = Uri.tryParse(site.contains('://') ? site : 'https://$site');
    return uri?.host.toLowerCase() ?? site.toLowerCase();
  }
}

class PasswordVault {
  static const _file = 'vault.json.enc';
  List<VaultEntry> entries = [];
  String? _master;

  bool get isUnlocked => _master != null;

  Future<bool> exists() async => dataFile(_file).exists();

  /// Creates a fresh vault (fails if one already exists).
  Future<void> create(String master) async {
    if (await exists()) throw StateError('vault exists');
    _master = master;
    entries = [];
    await _save();
  }

  /// Throws FormatException on wrong password.
  Future<void> unlock(String master) async {
    final raw = await dataFile(_file).readAsString();
    final plain = decryptSyncPackage(raw, master);
    final decoded = jsonDecode(plain);
    entries = [
      for (final e in (decoded as List))
        VaultEntry.fromJson(Map<String, dynamic>.from(e as Map)),
    ];
    _master = master;
  }

  void lock() {
    _master = null;
    entries = [];
  }

  Future<void> _save() async {
    final master = _master;
    if (master == null) throw StateError('vault locked');
    final plain = jsonEncode([for (final e in entries) e.toJson()]);
    final envelope = encryptSyncPackage(plain, master);
    final f = dataFile(_file);
    await f.writeAsString(envelope, flush: true);
  }

  Future<void> upsert(VaultEntry entry) async {
    final i = entries.indexWhere((e) => e.id == entry.id);
    if (i >= 0) {
      entries[i] = entry;
    } else {
      entries.add(entry);
    }
    await _save();
  }

  Future<void> remove(String id) async {
    entries.removeWhere((e) => e.id == id);
    await _save();
  }

  List<VaultEntry> forHost(String host) =>
      entries.where((e) => e.host == host.toLowerCase()).toList();
}

String newVaultId() =>
    DateTime.now().microsecondsSinceEpoch.toRadixString(36);

/// Strong random password (letters+digits+symbols, secure RNG).
String generatePassword({int length = 20}) {
  const chars =
      'abcdefghijkmnpqrstuvwxyzABCDEFGHJKLMNPQRSTUVWXYZ23456789!@#%^&*-_=+';
  final r = Random.secure();
  return List.generate(length, (_) => chars[r.nextInt(chars.length)]).join();
}

/// JS that fills the first visible username/password fields on the page.
/// Values are JSON-encoded so quotes in credentials cannot break out.
String autofillScript(String username, String password) {
  final u = jsonEncode(username);
  final p = jsonEncode(password);
  return '''
(function(){
  function setVal(el, v){
    if(!el) return false;
    el.focus();
    var proto = Object.getPrototypeOf(el);
    var desc = Object.getOwnPropertyDescriptor(proto, 'value');
    if(desc && desc.set) desc.set.call(el, v); else el.value = v;
    el.dispatchEvent(new Event('input', {bubbles:true}));
    el.dispatchEvent(new Event('change', {bubbles:true}));
    return true;
  }
  var pw = document.querySelector('input[type="password"]');
  var user = document.querySelector(
    'input[type="email"],input[autocomplete="username"],' +
    'input[name*="user" i],input[name*="email" i],input[type="text"]');
  var okU = setVal(user, $u);
  var okP = setVal(pw, $p);
  return (okU ? 'user ' : '') + (okP ? 'pass' : '');
})()
''';
}
