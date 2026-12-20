import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// Thin typed wrapper over SharedPreferences (contract: SPEC.md).
class Store {
  SharedPreferences? _prefs;

  Future<void> init() async {
    _prefs = await SharedPreferences.getInstance();
  }

  SharedPreferences get _p {
    final p = _prefs;
    if (p == null) throw StateError('Store.init() not called');
    return p;
  }

  String? getString(String key) => _p.getString(key);
  Future<void> setString(String key, String value) => _p.setString(key, value);

  bool? getBool(String key) => _p.getBool(key);
  Future<void> setBool(String key, bool value) => _p.setBool(key, value);

  int? getInt(String key) => _p.getInt(key);
  Future<void> setInt(String key, int value) => _p.setInt(key, value);

  double? getDouble(String key) => _p.getDouble(key);
  Future<void> setDouble(String key, double value) => _p.setDouble(key, value);

  List<String>? getStringList(String key) => _p.getStringList(key);
  Future<void> setStringList(String key, List<String> value) =>
      _p.setStringList(key, value);

  /// Decoded JSON value (Map/List/num/String/bool) or null when absent/corrupt.
  dynamic getJson(String key) {
    final raw = _p.getString(key);
    if (raw == null || raw.isEmpty) return null;
    try {
      return jsonDecode(raw);
    } catch (_) {
      return null;
    }
  }

  Future<void> setJson(String key, Object? value) =>
      _p.setString(key, jsonEncode(value));

  Future<void> remove(String key) => _p.remove(key);
  bool contains(String key) => _p.containsKey(key);
  Set<String> get keys => _p.getKeys();
}
