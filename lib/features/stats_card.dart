/// Privacy statistics card (Brave-style layout, Netline identity):
/// translucent dark card over the wallpaper with three big coloured
/// numbers — ads/trackers blocked (orange-red, compact like 4.4k),
/// estimated data saved in MB (blue), estimated time saved (white).
/// Numbers come from the real block counters (state.blockedTotal,
/// starting at zero); data/time are estimates and labeled as such.
/// Hide/show toggle is persisted.
import 'package:flutter/material.dart';

import '../state.dart';
import 'common.dart';
import 'logic.dart';

const _hiddenKey = 'stats_card_hidden';

class StatsCard extends StatefulWidget {
  const StatsCard({super.key, required this.state});
  final BrowserState state;
  @override
  State<StatsCard> createState() => _StatsCardState();
}

class _StatsCardState extends State<StatsCard> {
  BrowserState get state => widget.state;
  bool _hidden = false;
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    storeGet(state, _hiddenKey).then((v) {
      if (mounted) {
        setState(() {
          _hidden = v == '1';
          _loaded = true;
        });
      }
    });
  }

  Future<void> _setHidden(bool hidden) async {
    setState(() => _hidden = hidden);
    await storeSet(state, _hiddenKey, hidden ? '1' : '0');
  }

  @override
  Widget build(BuildContext context) {
    if (!_loaded) return const SizedBox.shrink();
    return Directionality(
      textDirection: state.rtl ? TextDirection.rtl : TextDirection.ltr,
      child: AnimatedBuilder(
        animation: state,
        builder: (context, _) {
          if (_hidden) {
            return Align(
              alignment: AlignmentDirectional.centerEnd,
              child: PressScale(
                onTap: () => _setHidden(false),
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.35),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                        color: Colors.white.withValues(alpha: 0.25)),
                  ),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    const Icon(Icons.shield_outlined,
                        color: Colors.white, size: 16),
                    const SizedBox(width: 6),
                    Text(tr(state, 'stats_show'),
                        style: const TextStyle(color: Colors.white)),
                  ]),
                ),
              ),
            );
          }
          final blocked = state.blockedTotal;
          final dataMb = estimatedBytesSaved(blocked) / (1024 * 1024);
          final top = state.blockedByHost.entries.toList()
            ..sort((a, b) => b.value.compareTo(a.value));
          return Container(
            padding: const EdgeInsets.fromLTRB(16, 12, 8, 14),
            decoration: BoxDecoration(
              // Translucent over the home wallpaper (no-blur safe fallback:
              // plain alpha surface, readable with or without glass blur).
              color: Colors.black.withValues(alpha: 0.38),
              borderRadius: BorderRadius.circular(20),
              border:
                  Border.all(color: Colors.white.withValues(alpha: 0.22)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(children: [
                  const Icon(Icons.shield_outlined,
                      color: Colors.white, size: 18),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(tr(state, 'stats_title'),
                        style: const TextStyle(
                            color: Colors.white,
                            fontSize: 15,
                            fontWeight: FontWeight.w700)),
                  ),
                  IconButton(
                    icon: const Icon(Icons.visibility_off_outlined,
                        color: Colors.white70, size: 19),
                    tooltip: tr(state, 'stats_hide'),
                    onPressed: () => _setHidden(true),
                  ),
                ]),
                const SizedBox(height: 6),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: _stat(
                        formatCompactCount(blocked),
                        tr(state, 'stats_blocked'),
                        const Color(0xFFFF6B35), // orange-red
                      ),
                    ),
                    Expanded(
                      child: _stat(
                        '${dataMb >= 100 ? dataMb.toStringAsFixed(0) : dataMb.toStringAsFixed(1)} MB',
                        tr(state, 'stats_saved'),
                        const Color(0xFF4C8DFF), // blue
                      ),
                    ),
                    Expanded(
                      child: _stat(
                        formatDurationShort(estimatedTimeSaved(blocked)),
                        tr(state, 'stats_time_saved'),
                        Colors.white,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(tr(state, 'stats_estimate_note'),
                    style: const TextStyle(
                        color: Colors.white70, fontSize: 11.5, height: 1.4)),
                if (top.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Text(tr(state, 'stats_top_sites'),
                      style: const TextStyle(
                          color: Colors.white, fontWeight: FontWeight.w600)),
                  const SizedBox(height: 4),
                  for (final e in top.take(5))
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 2),
                      child: Row(children: [
                        Expanded(
                            child: Text(e.key,
                                style: const TextStyle(color: Colors.white))),
                        Text(formatCompactCount(e.value),
                            style: const TextStyle(color: Colors.white70)),
                      ]),
                    ),
                ],
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _stat(String value, String label, Color color) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(value,
              style: TextStyle(
                  color: color, fontSize: 30, fontWeight: FontWeight.bold)),
          const SizedBox(height: 2),
          Text(label,
              style: const TextStyle(color: Colors.white, fontSize: 12.5)),
        ],
      );
}
