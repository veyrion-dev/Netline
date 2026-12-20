/// Encrypted password manager. Vault JSON is Keystore-encrypted at rest;
/// opening requires biometric auth via the engine. Autofill goes through
/// the shield's fillForm command; loginForm engine events offer to save.
import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';

import '../state.dart';
import 'common.dart';
import 'logic.dart';

const _vaultKey = 'passwords_vault_enc';

class PasswordsScreen extends StatefulWidget {
  const PasswordsScreen({super.key, required this.state});
  final BrowserState state;
  @override
  State<PasswordsScreen> createState() => _PasswordsScreenState();
}

class _PasswordsScreenState extends State<PasswordsScreen> {
  BrowserState get state => widget.state;
  bool _unlocked = false;
  bool _busy = false;
  List<Map<String, dynamic>> _items = [];
  String _query = '';
  final Set<int> _visible = {};
  StreamSubscription<Map<dynamic, dynamic>>? _sub;
  Map<String, dynamic>? _pendingSave; // from loginForm event

  @override
  void initState() {
    super.initState();
    final pending = state.pendingLogin;
    if (pending != null && (pending['host'] ?? '').isNotEmpty) {
      _pendingSave = {
        'host': pending['host'] ?? '',
        'username': pending['username'] ?? '',
        'password': '',
      };
    }
    _sub = engineEvents(state).listen((e) {
      if (e['type'] == 'loginForm') {
        final host = e['host']?.toString() ?? '';
        if (host.isEmpty) return;
        if (mounted) {
          setState(() => _pendingSave = {
                'host': host,
                'username': e['username']?.toString() ?? '',
                'password': e['password']?.toString() ?? '',
              });
        }
      }
    });
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  Future<void> _unlock() async {
    setState(() => _busy = true);
    final ok = await engineBiometric(state, tr(state, 'pw_title'));
    if (ok) {
      try {
        _items = await storeGetSecretList(state, _vaultKey);
      } catch (_) {
        _items = [];
      }
      _unlocked = true;
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _persist() => storeSetSecretList(state, _vaultKey, _items);

  String _generate() {
    const chars =
        'abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789!@#%^&*-_';
    final r = Random.secure();
    return List.generate(20, (_) => chars[r.nextInt(chars.length)]).join();
  }

  Future<void> _editItem({int? index, Map<String, dynamic>? prefill}) async {
    final hostCtrl = TextEditingController(
        text: prefill?['host']?.toString() ??
            (index != null ? _items[index]['host']?.toString() : ''));
    final userCtrl = TextEditingController(
        text: prefill?['username']?.toString() ??
            (index != null ? _items[index]['username']?.toString() : ''));
    final passCtrl = TextEditingController(
        text: prefill?['password']?.toString() ??
            (index != null ? _items[index]['password']?.toString() : ''));
    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr(state, 'pw_add')),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(
                controller: hostCtrl,
                decoration: InputDecoration(labelText: tr(state, 'pw_site'))),
            TextField(
                controller: userCtrl,
                decoration:
                    InputDecoration(labelText: tr(state, 'pw_username'))),
            TextField(
                controller: passCtrl,
                decoration:
                    InputDecoration(labelText: tr(state, 'pw_password'))),
            const SizedBox(height: 8),
            TextButton.icon(
              icon: const Icon(Icons.auto_fix_high),
              label: Text(tr(state, 'pw_generate')),
              onPressed: () => passCtrl.text = _generate(),
            ),
          ]),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(tr(state, 'cancel'))),
          TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(tr(state, 'save'))),
        ],
      ),
    );
    if (saved != true) return;
    final entry = {
      'host': hostCtrl.text.trim().toLowerCase(),
      'username': userCtrl.text.trim(),
      'password': passCtrl.text,
      'updated': DateTime.now().millisecondsSinceEpoch,
    };
    if (entry['host'].toString().isEmpty) return;
    setState(() {
      if (index != null) {
        _items[index] = entry;
      } else {
        _items = [entry, ..._items];
      }
    });
    await _persist();
  }

  Future<void> _fillCurrent() async {
    final host = hostOf(state.active.url);
    final match = _items.where((i) {
      final h = i['host'].toString();
      return host == h || host.endsWith('.$h') || h.endsWith('.$host');
    }).toList();
    if (match.isEmpty) {
      state.toast(tr(state, 'pw_fill_none'));
      return;
    }
    final item = match.first;
    try {
      await engineShield(state, 'fillForm', {
        'username': item['username'].toString(),
        'password': item['password'].toString(),
      });
      state.toast(tr(state, 'pw_filled'));
    } catch (_) {
      state.toast(tr(state, 'failed'));
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_unlocked) {
      return FeatureScaffold(
        state: state,
        titleKey: 'pw_title',
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              const Icon(Icons.lock_outline, size: 56),
              const SizedBox(height: 16),
              Text(tr(state, 'pw_locked'),
                  textAlign: TextAlign.center,
                  style: const TextStyle(height: 1.5)),
              const SizedBox(height: 20),
              FeatureButton(
                label: tr(state, 'pw_unlock'),
                icon: Icons.fingerprint,
                onPressed: _busy ? null : _unlock,
              ),
            ]),
          ),
        ),
      );
    }
    final filtered = _items
        .asMap()
        .entries
        .where((e) =>
            _query.isEmpty ||
            e.value['host'].toString().contains(_query) ||
            e.value['username'].toString().contains(_query))
        .toList();
    return FeatureScaffold(
      state: state,
      titleKey: 'pw_title',
      actions: [
        IconButton(
          icon: const Icon(Icons.lock),
          tooltip: tr(state, 'pw_lock_now'),
          onPressed: () => setState(() {
            _unlocked = false;
            _items = [];
            _visible.clear();
          }),
        ),
      ],
      child: ListView(
        physics: listPhysics,
        padding: const EdgeInsets.all(16),
        children: [
          if (_pendingSave != null) ...[
            FeatureCard(
              child: Row(children: [
                Expanded(
                  child: Text(
                      '${tr(state, 'pw_save_prompt')} ${_pendingSave!['host']}'),
                ),
                FeatureButton(
                  label: tr(state, 'save'),
                  onPressed: () async {
                    final p = _pendingSave!;
                    setState(() => _pendingSave = null);
                    await _editItem(prefill: p);
                  },
                ),
                IconButton(
                  icon: const Icon(Icons.close),
                  onPressed: () => setState(() => _pendingSave = null),
                ),
              ]),
            ),
            const SizedBox(height: 12),
          ],
          FeatureButton(
            label: tr(state, 'pw_add'),
            icon: Icons.add,
            onPressed: () => _editItem(),
          ),
          const SizedBox(height: 8),
          FeatureButton(
            label: tr(state, 'pw_fill'),
            icon: Icons.login,
            onPressed: _fillCurrent,
          ),
          const SizedBox(height: 12),
          TextField(
            decoration: InputDecoration(
              hintText: tr(state, 'search'),
              prefixIcon: const Icon(Icons.search),
              border: const OutlineInputBorder(),
            ),
            onChanged: (v) => setState(() => _query = v.trim().toLowerCase()),
          ),
          const SizedBox(height: 12),
          if (filtered.isEmpty)
            emptyNote(state, 'empty')
          else
            for (final entry in filtered) ...[
              FeatureCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(entry.value['host'].toString(),
                        style: const TextStyle(
                            fontSize: 16, fontWeight: FontWeight.w700)),
                    Text(entry.value['username'].toString()),
                    Text(
                      _visible.contains(entry.key)
                          ? entry.value['password'].toString()
                          : '••••••••••',
                      style: const TextStyle(letterSpacing: 1.5),
                    ),
                    Wrap(spacing: 4, children: [
                      TextButton.icon(
                        icon: Icon(_visible.contains(entry.key)
                            ? Icons.visibility_off
                            : Icons.visibility),
                        label: Text(tr(state,
                            _visible.contains(entry.key) ? 'pw_hide' : 'pw_show')),
                        onPressed: () => setState(() {
                          _visible.contains(entry.key)
                              ? _visible.remove(entry.key)
                              : _visible.add(entry.key);
                        }),
                      ),
                      TextButton.icon(
                        icon: const Icon(Icons.copy),
                        label: Text(tr(state, 'copy')),
                        onPressed: () =>
                            copyText(state, entry.value['password'].toString()),
                      ),
                      TextButton.icon(
                        icon: const Icon(Icons.edit_outlined),
                        label: Text(tr(state, 'edit')),
                        onPressed: () => _editItem(index: entry.key),
                      ),
                      TextButton.icon(
                        icon: const Icon(Icons.delete_outline),
                        label: Text(tr(state, 'delete')),
                        onPressed: () async {
                          final ok = await confirmDialog(
                              context, state, tr(state, 'delete'));
                          if (!ok) return;
                          setState(() => _items.removeAt(entry.key));
                          await _persist();
                        },
                      ),
                    ]),
                  ],
                ),
              ),
              const SizedBox(height: 8),
            ],
        ],
      ),
    );
  }
}
