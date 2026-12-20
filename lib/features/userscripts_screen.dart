/// Userscripts + custom CSS (per-site or global), pushed to the shield via
/// shieldCommand setUserscripts / setCustomCss. Element zapper via
/// shieldCommand zapElement on the current page.
import 'package:flutter/material.dart';

import '../state.dart';
import 'common.dart';
import 'logic.dart';

const _scriptsKey = 'userscripts';

class UserscriptsScreen extends StatefulWidget {
  const UserscriptsScreen({super.key, required this.state});
  final BrowserState state;
  @override
  State<UserscriptsScreen> createState() => _UserscriptsScreenState();
}

class _UserscriptsScreenState extends State<UserscriptsScreen> {
  BrowserState get state => widget.state;
  List<Map<String, dynamic>> _items = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    _items = await storeGetJsonList(state, _scriptsKey);
    if (mounted) setState(() {});
  }

  Future<void> _persistAndPush() async {
    await storeSetJsonList(state, _scriptsKey, _items);
    final scripts = _items
        .where((i) => i['kind'] == 'script')
        .map((i) => {
              'name': i['name'],
              'match': i['match'],
              'code': i['code'],
              'enabled': i['enabled'] == true,
            })
        .toList();
    final css = _items
        .where((i) => i['kind'] == 'css')
        .map((i) => {
              'name': i['name'],
              'match': i['match'],
              'code': i['code'],
              'enabled': i['enabled'] == true,
            })
        .toList();
    try {
      await engineShield(state, 'setUserscripts', {'scripts': scripts});
      await engineShield(state, 'setCustomCss', {'css': css});
    } catch (_) {
      state.toast(tr(state, 'failed'));
    }
  }

  Future<void> _edit(String kind, {int? index}) async {
    final nameCtrl = TextEditingController(
        text: index != null ? _items[index]['name'].toString() : '');
    final matchCtrl = TextEditingController(
        text: index != null
            ? _items[index]['match'].toString()
            : (hostOf(state.active.url).isEmpty
                ? '*'
                : hostOf(state.active.url)));
    final codeCtrl = TextEditingController(
        text: index != null ? _items[index]['code'].toString() : '');
    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr(state, kind == 'css' ? 'us_add_css' : 'us_add_script')),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(
              controller: nameCtrl,
              decoration: InputDecoration(labelText: tr(state, 'name')),
            ),
            TextField(
              controller: matchCtrl,
              decoration: InputDecoration(labelText: tr(state, 'us_match')),
            ),
            TextField(
              controller: codeCtrl,
              minLines: 5,
              maxLines: 12,
              style: const TextStyle(fontFamily: 'monospace', fontSize: 13),
              decoration: InputDecoration(labelText: tr(state, 'us_code')),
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
    if (saved != true || codeCtrl.text.trim().isEmpty) return;
    setState(() {
      final entry = {
        'kind': kind,
        'name': nameCtrl.text.trim().isEmpty
            ? (kind == 'css' ? 'CSS' : 'Script')
            : nameCtrl.text.trim(),
        'match': matchCtrl.text.trim().isEmpty ? '*' : matchCtrl.text.trim(),
        'code': codeCtrl.text,
        'enabled': index != null ? _items[index]['enabled'] == true : true,
      };
      if (index != null) {
        _items[index] = entry;
      } else {
        _items = [entry, ..._items];
      }
    });
    await _persistAndPush();
  }

  Future<void> _zap() async {
    try {
      await engineShield(state, 'zapElement', {});
      state.toast(tr(state, 'us_zap_hint'));
      if (mounted) Navigator.of(context).maybePop();
    } catch (_) {
      state.toast(tr(state, 'failed'));
    }
  }

  @override
  Widget build(BuildContext context) {
    return FeatureScaffold(
      state: state,
      titleKey: 'us_title',
      child: ListView(
        physics: listPhysics,
        padding: const EdgeInsets.all(16),
        children: [
          Wrap(spacing: 8, runSpacing: 8, children: [
            FeatureButton(
              label: tr(state, 'us_add_script'),
              icon: Icons.code,
              onPressed: () => _edit('script'),
            ),
            FeatureButton(
              label: tr(state, 'us_add_css'),
              icon: Icons.style_outlined,
              filled: false,
              onPressed: () => _edit('css'),
            ),
            FeatureButton(
              label: tr(state, 'us_zap'),
              icon: Icons.ads_click_outlined,
              filled: false,
              onPressed: _zap,
            ),
          ]),
          const SizedBox(height: 16),
          if (_items.isEmpty)
            emptyNote(state, 'us_empty')
          else
            for (var i = 0; i < _items.length; i++) ...[
              FeatureCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(children: [
                      Icon(_items[i]['kind'] == 'css'
                          ? Icons.style_outlined
                          : Icons.code),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(_items[i]['name'].toString(),
                                style: const TextStyle(
                                    fontWeight: FontWeight.w700)),
                            Text(
                              '${tr(state, _items[i]['kind'] == 'css' ? 'us_css' : 'us_script')} • ${_items[i]['match']}',
                              style: const TextStyle(fontSize: 13),
                            ),
                          ],
                        ),
                      ),
                      Switch(
                        value: _items[i]['enabled'] == true,
                        onChanged: (v) async {
                          setState(() => _items[i]['enabled'] = v);
                          await _persistAndPush();
                        },
                      ),
                    ]),
                    Wrap(spacing: 4, children: [
                      TextButton.icon(
                        icon: const Icon(Icons.edit_outlined),
                        label: Text(tr(state, 'edit')),
                        onPressed: () =>
                            _edit(_items[i]['kind'].toString(), index: i),
                      ),
                      TextButton.icon(
                        icon: const Icon(Icons.delete_outline),
                        label: Text(tr(state, 'delete')),
                        onPressed: () async {
                          final ok = await confirmDialog(
                              context, state, tr(state, 'delete'));
                          if (!ok) return;
                          setState(() => _items.removeAt(i));
                          await _persistAndPush();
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
