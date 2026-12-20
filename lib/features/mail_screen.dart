/// Temporary email via the mail.tm API (personal use: no daily limit,
/// no counter — only mail.tm's own rate limit, handled with polite
/// exponential backoff + automatic retry on 429).
/// Attribution link to mail.tm is shown and tappable, per their terms.
import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';

import '../state.dart';
import 'common.dart';
import 'logic.dart';

const _api = 'https://api.mail.tm';
const _currentKey = 'mail_current_enc'; // encrypted {address,password,id}
const _historyKey = 'mail_history_enc'; // encrypted list of past mailboxes

class _Mailbox {
  _Mailbox(this.address, this.password, this.id);
  final String address;
  final String password;
  final String id;
  Map<String, dynamic> toJson() =>
      {'address': address, 'password': password, 'id': id};
  static _Mailbox fromJson(Map<String, dynamic> m) => _Mailbox(
      m['address'].toString(), m['password'].toString(), m['id'].toString());
}

class MailScreen extends StatefulWidget {
  const MailScreen({super.key, required this.state});
  final BrowserState state;
  @override
  State<MailScreen> createState() => _MailScreenState();
}

class _MailScreenState extends State<MailScreen> {
  BrowserState get state => widget.state;
  _Mailbox? _box;
  String? _token;
  List<Map<String, dynamic>> _messages = [];
  List<_Mailbox> _history = [];
  bool _busy = false;
  bool _rateLimited = false;
  String? _error;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _restore();
    _timer = Timer.periodic(const Duration(seconds: 15), (_) {
      if (_box != null && !_busy) _fetchMessages(silent: true);
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _onRateLimited(Duration wait) {
    if (mounted) setState(() => _rateLimited = true);
  }

  Future<HttpResult> _req(String method, String path,
      {Map<String, dynamic>? body, bool auth = false}) {
    return httpJson(method, '$_api$path',
        body: body,
        headers: auth && _token != null
            ? {'Authorization': 'Bearer $_token'}
            : null,
        onRateLimited: _onRateLimited);
  }

  Future<void> _restore() async {
    try {
      final hist = await storeGetSecretList(state, _historyKey);
      _history = hist.map(_Mailbox.fromJson).toList();
      final cur = await storeGetSecretList(state, _currentKey);
      if (cur.isNotEmpty) {
        _box = _Mailbox.fromJson(cur.first);
        await _login();
        await _fetchMessages(silent: true);
      }
    } catch (_) {
      // Corrupted/old data: start clean rather than crash.
      _box = null;
    }
    if (mounted) setState(() {});
  }

  Future<void> _persist() async {
    await storeSetSecretList(
        state, _currentKey, _box == null ? [] : [_box!.toJson()]);
    await storeSetSecretList(
        state, _historyKey, _history.map((b) => b.toJson()).toList());
  }

  String _randomLocal() {
    const chars = 'abcdefghijklmnopqrstuvwxyz0123456789';
    final r = Random.secure();
    return 'nl${List.generate(12, (_) => chars[r.nextInt(chars.length)]).join()}';
  }

  String _randomPassword() {
    const chars =
        'abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789';
    final r = Random.secure();
    return List.generate(24, (_) => chars[r.nextInt(chars.length)]).join();
  }

  Future<void> _create() async {
    setState(() {
      _busy = true;
      _error = null;
      _rateLimited = false;
    });
    try {
      final domainsRes = await _req('GET', '/domains');
      final members = (domainsRes.json is Map)
          ? (domainsRes.json['hydra:member'] as List? ?? [])
          : [];
      if (domainsRes.status != 200 || members.isEmpty) {
        throw StateError('domains ${domainsRes.status}');
      }
      final domain = (members.first as Map)['domain'].toString();
      final address = '${_randomLocal()}@$domain';
      final password = _randomPassword();
      final created = await _req('POST', '/accounts',
          body: {'address': address, 'password': password});
      if (created.status != 201 && created.status != 200) {
        throw StateError('create ${created.status}');
      }
      final id = (created.json as Map)['id'].toString();
      if (_box != null &&
          !_history.any((b) => b.address == _box!.address)) {
        _history = [_box!, ..._history].take(20).toList();
      }
      _box = _Mailbox(address, password, id);
      _messages = [];
      await _login();
      await _persist();
      await _fetchMessages(silent: true);
      state.toast(tr(state, 'mail_created'));
    } catch (_) {
      _error = tr(state, 'no_connection');
    }
    if (mounted) {
      setState(() {
        _busy = false;
        _rateLimited = false;
      });
    }
  }

  Future<void> _login() async {
    if (_box == null) return;
    final res = await _req('POST', '/token',
        body: {'address': _box!.address, 'password': _box!.password});
    if (res.status == 200 && res.json is Map) {
      _token = (res.json as Map)['token']?.toString();
    } else {
      _token = null;
    }
  }

  Future<void> _fetchMessages({bool silent = false}) async {
    if (_box == null) return;
    if (_token == null) await _login();
    if (_token == null) {
      if (!silent && mounted) setState(() => _error = tr(state, 'error'));
      return;
    }
    try {
      var res = await _req('GET', '/messages', auth: true);
      if (res.status == 401) {
        await _login(); // token expired — refresh once
        res = await _req('GET', '/messages', auth: true);
      }
      if (res.status == 200 && res.json is Map) {
        final members = (res.json['hydra:member'] as List? ?? [])
            .whereType<Map>()
            .map((m) => m.map((k, v) => MapEntry(k.toString(), v)))
            .toList();
        if (mounted) {
          setState(() {
            _messages = members;
            _rateLimited = false;
            _error = null;
          });
        }
      } else if (!silent && mounted) {
        setState(() => _error = tr(state, 'error'));
      }
    } catch (_) {
      if (!silent && mounted) {
        setState(() => _error = tr(state, 'no_connection'));
      }
    }
  }

  Future<void> _deleteBox() async {
    if (_box == null) return;
    final ok = await confirmDialog(
        context, state, tr(state, 'mail_delete_confirm'));
    if (!ok) return;
    setState(() => _busy = true);
    try {
      if (_token == null) await _login();
      await _req('DELETE', '/accounts/${_box!.id}', auth: true);
    } catch (_) {/* local cleanup regardless */}
    _history.removeWhere((b) => b.address == _box!.address);
    _box = null;
    _token = null;
    _messages = [];
    await _persist();
    state.toast(tr(state, 'mail_deleted'));
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _restoreBox(_Mailbox box) async {
    setState(() => _busy = true);
    if (_box != null && _box!.address != box.address) {
      _history = [
        _box!,
        ..._history.where((b) => b.address != _box!.address)
      ].take(20).toList();
    }
    _history.removeWhere((b) => b.address == box.address);
    _box = box;
    _token = null;
    _messages = [];
    await _login();
    await _persist();
    await _fetchMessages();
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _openMessage(Map<String, dynamic> summary) async {
    setState(() => _busy = true);
    Map<String, dynamic> full = summary;
    try {
      final res = await _req('GET', '/messages/${summary['id']}', auth: true);
      if (res.status == 200 && res.json is Map) {
        full = (res.json as Map).map((k, v) => MapEntry(k.toString(), v));
      }
    } catch (_) {/* show summary */}
    if (!mounted) return;
    setState(() => _busy = false);
    final text = (full['text']?.toString().trim().isNotEmpty ?? false)
        ? full['text'].toString()
        : htmlToText(((full['html'] as List?)?.join('\n') ?? '').toString());
    final subject = (full['subject']?.toString().isNotEmpty ?? false)
        ? full['subject'].toString()
        : tr(state, 'mail_no_subject');
    final from = (full['from'] is Map)
        ? ((full['from'] as Map)['address']?.toString() ?? '')
        : '';
    final codes = extractOtpCodes('$subject\n$text');
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => Directionality(
        textDirection: state.rtl ? TextDirection.rtl : TextDirection.ltr,
        child: Scaffold(
          appBar: AppBar(title: Text(subject, overflow: TextOverflow.ellipsis)),
          body: ListView(
            physics: listPhysics,
            padding: const EdgeInsets.all(16),
            children: [
              Text('${tr(state, 'mail_from')}: $from',
                  style: const TextStyle(fontWeight: FontWeight.w600)),
              const SizedBox(height: 12),
              for (final code in codes) ...[
                FeatureCard(
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(tr(state, 'mail_otp'),
                                style: const TextStyle(fontSize: 13)),
                            Text(code,
                                style: const TextStyle(
                                    fontSize: 26,
                                    fontWeight: FontWeight.bold,
                                    letterSpacing: 3)),
                          ],
                        ),
                      ),
                      FeatureButton(
                        label: tr(state, 'copy'),
                        icon: Icons.copy,
                        onPressed: () => copyText(state, code),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
              ],
              SelectableText(text.isEmpty ? subject : text,
                  style: const TextStyle(fontSize: 15, height: 1.6)),
            ],
          ),
        ),
      ),
    ));
  }

  @override
  Widget build(BuildContext context) {
    return FeatureScaffold(
      state: state,
      titleKey: 'mail_title',
      actions: [
        IconButton(
          icon: const Icon(Icons.refresh),
          tooltip: tr(state, 'refresh'),
          onPressed: _box == null || _busy ? null : () => _fetchMessages(),
        ),
      ],
      child: ListView(
        physics: listPhysics,
        padding: const EdgeInsets.all(16),
        children: [
          if (_rateLimited) ...[
            FeatureCard(child: Text(tr(state, 'mail_rate_wait'))),
            const SizedBox(height: 12),
          ],
          if (_error != null) ...[
            FeatureCard(
              child: Row(children: [
                Expanded(child: Text(_error!)),
                FeatureButton(
                    label: tr(state, 'retry'),
                    filled: false,
                    onPressed: _busy ? null : _create),
              ]),
            ),
            const SizedBox(height: 12),
          ],
          if (_box == null) ...[
            emptyNote(state, 'mail_none'),
            FeatureButton(
              label: tr(state, 'mail_create'),
              icon: Icons.mail_outline,
              onPressed: _busy ? null : _create,
            ),
          ] else ...[
            FeatureCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(tr(state, 'mail_address'),
                      style: const TextStyle(fontSize: 13)),
                  const SizedBox(height: 4),
                  SelectableText(_box!.address,
                      style: const TextStyle(
                          fontSize: 17, fontWeight: FontWeight.w700)),
                  const SizedBox(height: 12),
                  Wrap(spacing: 8, runSpacing: 8, children: [
                    FeatureButton(
                      label: tr(state, 'copy'),
                      icon: Icons.copy,
                      onPressed: () => copyText(state, _box!.address),
                    ),
                    FeatureButton(
                      label: tr(state, 'mail_create'),
                      icon: Icons.add,
                      filled: false,
                      onPressed: _busy ? null : _create,
                    ),
                    FeatureButton(
                      label: tr(state, 'mail_delete_box'),
                      icon: Icons.delete_outline,
                      filled: false,
                      onPressed: _busy ? null : _deleteBox,
                    ),
                  ]),
                  const SizedBox(height: 8),
                  Text(tr(state, 'mail_auto_note'),
                      style: const TextStyle(fontSize: 12.5)),
                ],
              ),
            ),
            const SizedBox(height: 18),
            Text(tr(state, 'mail_inbox'),
                style:
                    const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
            const SizedBox(height: 8),
            if (_busy) const Center(child: CircularProgressIndicator()),
            if (_messages.isEmpty && !_busy)
              emptyNote(state, 'mail_empty')
            else
              for (final m in _messages) ...[
                FeatureCard(
                  onTap: () => _openMessage(m),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        (m['subject']?.toString().isNotEmpty ?? false)
                            ? m['subject'].toString()
                            : tr(state, 'mail_no_subject'),
                        style: TextStyle(
                            fontWeight: (m['seen'] == true)
                                ? FontWeight.normal
                                : FontWeight.w700),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        (m['from'] is Map)
                            ? ((m['from'] as Map)['address']?.toString() ?? '')
                            : '',
                        style: const TextStyle(fontSize: 13),
                      ),
                      if ((m['intro']?.toString().isNotEmpty ?? false))
                        Text(m['intro'].toString(),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 13)),
                    ],
                  ),
                ),
                const SizedBox(height: 8),
              ],
          ],
          if (_history.isNotEmpty) ...[
            const SizedBox(height: 18),
            Text(tr(state, 'mail_history'),
                style:
                    const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
            const SizedBox(height: 8),
            for (final b in _history) ...[
              FeatureCard(
                child: Row(children: [
                  Expanded(child: Text(b.address)),
                  FeatureButton(
                    label: tr(state, 'mail_restore'),
                    filled: false,
                    onPressed: _busy ? null : () => _restoreBox(b),
                  ),
                ]),
              ),
              const SizedBox(height: 8),
            ],
          ],
          const SizedBox(height: 24),
          // mail.tm attribution (required by their terms) — visible + tappable.
          Center(
            child: PressScale(
              onTap: () => state.openTab('https://mail.tm'),
              child: Padding(
                padding: const EdgeInsets.all(8),
                child: Text(
                  tr(state, 'mail_powered'),
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.primary,
                    decoration: TextDecoration.underline,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
