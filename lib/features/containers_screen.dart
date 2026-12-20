/// Containers / profiles: isolated cookie+site-data contexts (engine
/// createTab container parameter; container name is its identifier),
/// persisted via BrowserState.saveAll().
import 'package:flutter/material.dart';

import '../state.dart';
import 'common.dart';

const _palette = <int>[
  0xFF4C8DFF, 0xFF34C759, 0xFFFF9500, 0xFFFF3B30,
  0xFFAF52DE, 0xFF00C7BE, 0xFFFFCC00, 0xFFFF6482,
];

class ContainersScreen extends StatefulWidget {
  const ContainersScreen({super.key, required this.state});
  final BrowserState state;
  @override
  State<ContainersScreen> createState() => _ContainersScreenState();
}

class _ContainersScreenState extends State<ContainersScreen> {
  BrowserState get state => widget.state;
  List<ContainerInfo> get _containers => state.containers;

  Future<void> _persist() => state.saveAll();

  Future<void> _edit({int? index}) async {
    final nameCtrl = TextEditingController(
        text: index != null ? _containers[index].name : '');
    var color = index != null
        ? _containers[index].color
        : _palette[_containers.length % _palette.length];
    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: Text(tr(state, 'cont_add')),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(
              controller: nameCtrl,
              decoration: InputDecoration(labelText: tr(state, 'name')),
            ),
            const SizedBox(height: 12),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: Text(tr(state, 'cont_color')),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 10,
              children: [
                for (final c in _palette)
                  PressScale(
                    onTap: () => setLocal(() => color = c),
                    child: Container(
                      width: 36,
                      height: 36,
                      decoration: BoxDecoration(
                        color: Color(c),
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: color == c
                              ? Theme.of(ctx).colorScheme.onSurface
                              : Colors.transparent,
                          width: 3,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ]),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: Text(tr(state, 'cancel'))),
            TextButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: Text(tr(state, 'save'))),
          ],
        ),
      ),
    );
    if (saved != true || nameCtrl.text.trim().isEmpty) return;
    setState(() {
      final entry =
          ContainerInfo(name: nameCtrl.text.trim(), color: color);
      if (index != null) {
        _containers[index] = entry;
      } else {
        _containers.add(entry);
      }
    });
    await _persist();
  }

  @override
  Widget build(BuildContext context) {
    return FeatureScaffold(
      state: state,
      titleKey: 'cont_title',
      child: ListView(
        physics: listPhysics,
        padding: const EdgeInsets.all(16),
        children: [
          FeatureCard(child: Text(tr(state, 'cont_note'),
              style: const TextStyle(height: 1.5))),
          const SizedBox(height: 12),
          FeatureButton(
            label: tr(state, 'cont_add'),
            icon: Icons.add,
            onPressed: () => _edit(),
          ),
          const SizedBox(height: 16),
          if (_containers.isEmpty)
            emptyNote(state, 'cont_empty')
          else
            for (var i = 0; i < _containers.length; i++) ...[
              FeatureCard(
                child: Row(children: [
                  Container(
                    width: 18,
                    height: 18,
                    decoration: BoxDecoration(
                      color: Color(_containers[i].color),
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(_containers[i].name,
                        style: const TextStyle(
                            fontSize: 16, fontWeight: FontWeight.w600)),
                  ),
                  IconButton(
                    icon: const Icon(Icons.edit_outlined),
                    tooltip: tr(state, 'edit'),
                    onPressed: () => _edit(index: i),
                  ),
                  IconButton(
                    icon: const Icon(Icons.delete_outline),
                    tooltip: tr(state, 'delete'),
                    onPressed: () async {
                      final ok = await confirmDialog(
                          context, state, tr(state, 'delete'));
                      if (!ok) return;
                      setState(() => _containers.removeAt(i));
                      await _persist();
                    },
                  ),
                ]),
              ),
              const SizedBox(height: 6),
              FeatureButton(
                label: tr(state, 'cont_open_tab'),
                icon: Icons.open_in_new,
                filled: false,
                onPressed: () {
                  state.openTab('about:blank',
                      container: _containers[i].name);
                  Navigator.of(context).maybePop();
                },
              ),
              const SizedBox(height: 14),
            ],
        ],
      ),
    );
  }
}
