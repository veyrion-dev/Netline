/// Firefox add-ons via the engine: install from AMO/.xpi URL or file,
/// enable/disable/uninstall. GeckoView decides compatibility.
import 'package:flutter/material.dart';

import '../state.dart';
import 'common.dart';

class AddonsScreen extends StatefulWidget {
  const AddonsScreen({super.key, required this.state});
  final BrowserState state;
  @override
  State<AddonsScreen> createState() => _AddonsScreenState();
}

class _AddonsScreenState extends State<AddonsScreen> {
  BrowserState get state => widget.state;
  List<Map<String, dynamic>> _addons = [];
  final _urlCtrl = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _urlCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _busy = true);
    try {
      final r = await engineCall(state, 'listAddons', [], {});
      if (r is List) {
        _addons = r
            .whereType<Map>()
            .map((m) => m.map((k, v) => MapEntry(k.toString(), v)))
            .toList();
      }
      _error = null;
    } catch (e) {
      _error = '${tr(state, 'failed')}: $e';
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _installUrl() async {
    var url = _urlCtrl.text.trim();
    if (url.isEmpty) return;
    if (!url.startsWith('http')) url = 'https://$url';
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await engineCall(state, 'installAddon', [url], {#url: url});
      _urlCtrl.clear();
      state.toast(tr(state, 'addons_installed'));
      await _load();
    } catch (e) {
      setState(() => _error = '${tr(state, 'failed')}: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _installFile() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final path = await enginePickFile(state, '*/*');
      if (path == null) return;
      await engineCall(state, 'installAddonFile', [path], {#path: path});
      state.toast(tr(state, 'addons_installed'));
      await _load();
    } catch (e) {
      setState(() => _error = '${tr(state, 'failed')}: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return FeatureScaffold(
      state: state,
      titleKey: 'addons_title',
      actions: [
        IconButton(
          icon: const Icon(Icons.refresh),
          tooltip: tr(state, 'refresh'),
          onPressed: _busy ? null : _load,
        ),
      ],
      child: ListView(
        physics: listPhysics,
        padding: const EdgeInsets.all(16),
        children: [
          FeatureCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(tr(state, 'addons_note'),
                    style: const TextStyle(height: 1.5)),
                const SizedBox(height: 12),
                TextField(
                  controller: _urlCtrl,
                  keyboardType: TextInputType.url,
                  decoration: InputDecoration(
                    labelText: tr(state, 'addons_install_url'),
                    hintText:
                        'https://addons.mozilla.org/firefox/addon/…',
                    border: const OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                Wrap(spacing: 8, runSpacing: 8, children: [
                  FeatureButton(
                    label: tr(state, 'add'),
                    icon: Icons.extension_outlined,
                    onPressed: _busy ? null : _installUrl,
                  ),
                  FeatureButton(
                    label: tr(state, 'addons_install_file'),
                    icon: Icons.folder_open_outlined,
                    filled: false,
                    onPressed: _busy ? null : _installFile,
                  ),
                  FeatureButton(
                    label: tr(state, 'addons_browse'),
                    icon: Icons.open_in_new,
                    filled: false,
                    onPressed: () => state
                        .openTab('https://addons.mozilla.org/android/'),
                  ),
                ]),
                if (_error != null) ...[
                  const SizedBox(height: 8),
                  Text(_error!),
                ],
              ],
            ),
          ),
          const SizedBox(height: 16),
          if (_busy) const Center(child: CircularProgressIndicator()),
          if (_addons.isEmpty && !_busy)
            emptyNote(state, 'addons_empty')
          else
            for (final addon in _addons) ...[
              FeatureCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(children: [
                      const Icon(Icons.extension),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(addon['name']?.toString() ?? '',
                                style: const TextStyle(
                                    fontWeight: FontWeight.w700)),
                            Text(
                              [
                                if ((addon['version']?.toString() ?? '')
                                    .isNotEmpty)
                                  'v${addon['version']}',
                                addon['enabled'] == true
                                    ? tr(state, 'enabled')
                                    : tr(state, 'disabled'),
                              ].join(' • '),
                              style: const TextStyle(fontSize: 13),
                            ),
                          ],
                        ),
                      ),
                      Switch(
                        value: addon['enabled'] == true,
                        onChanged: (v) async {
                          final id = addon['id'].toString();
                          try {
                            await engineCall(state, 'setAddonEnabled',
                                [id, v], {#id: id, #enabled: v});
                            await _load();
                          } catch (_) {
                            state.toast(tr(state, 'failed'));
                          }
                        },
                      ),
                    ]),
                    if ((addon['description']?.toString() ?? '').isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: Text(addon['description'].toString(),
                            style: const TextStyle(fontSize: 13)),
                      ),
                    TextButton.icon(
                      icon: const Icon(Icons.delete_outline),
                      label: Text(tr(state, 'addons_uninstall')),
                      onPressed: () async {
                        final ok = await confirmDialog(
                            context, state, tr(state, 'addons_uninstall'));
                        if (!ok) return;
                        final id = addon['id'].toString();
                        try {
                          await engineCall(state, 'uninstallAddon', [id],
                              {#id: id});
                          await _load();
                        } catch (_) {
                          state.toast(tr(state, 'failed'));
                        }
                      },
                    ),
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
