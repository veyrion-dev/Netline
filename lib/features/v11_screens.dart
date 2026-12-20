/// Netline v1.1.0 feature screens: offline pages + PDF viewer, per-site
/// permissions, bookmark/password import, send/receive tab, system autofill,
/// page translation sheet, media download sheet and the v1.1 settings
/// section. Bilingual (Arabic/English) with local literals so no string-file
/// edit is needed; glass cards + PressScale spring feedback throughout.
/// Passwords are never shown in previews or logged anywhere in this file.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../state.dart';
import '../theme.dart';
import 'common.dart';
import 'logic.dart' show hostOf;
import 'v11_logic.dart';

const _vaultKey = 'passwords_vault_enc';

/// Local bilingual literal: Arabic when the UI language is Arabic.
String _l(BrowserState s, String en, String ar) => s.lang == 'ar' ? ar : en;

String _fmtBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
  if (bytes < 1024 * 1024 * 1024) {
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }
  return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
}

String _fmtDate(int ms) {
  if (ms <= 0) return '—';
  final d = DateTime.fromMillisecondsSinceEpoch(ms);
  String two(int v) => v.toString().padLeft(2, '0');
  return '${two(d.day)}/${two(d.month)}/${d.year} ${two(d.hour)}:${two(d.minute)}';
}

String _hostOnly(String raw) {
  var s = raw.trim().toLowerCase();
  if (s.contains('://')) s = Uri.tryParse(s)?.host ?? s;
  s = s.split('/').first.split('?').first.split('#').first;
  if (s.contains('@')) s = s.split('@').last;
  if (s.contains(':')) s = s.split(':').first;
  return s;
}

/// Scaffold with a literal (already-localised) title, RTL-safe.
class _V11Scaffold extends StatelessWidget {
  const _V11Scaffold({
    required this.state,
    required this.title,
    required this.child,
    this.actions,
  });
  final BrowserState state;
  final String title;
  final Widget child;
  final List<Widget>? actions;

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: state.rtl ? TextDirection.rtl : TextDirection.ltr,
      child: Scaffold(
        appBar: AppBar(title: Text(title), actions: actions),
        body: SafeArea(child: child),
      ),
    );
  }
}

Widget _sectionTitle(String text) => Padding(
  padding: const EdgeInsets.only(bottom: 8, top: 4),
  child: Text(
    text,
    style: const TextStyle(
      fontSize: 17,
      fontWeight: FontWeight.w700,
      color: Color(0xFF1FB6C1),
      decoration: TextDecoration.none,
    ),
  ),
);

Widget _note(String text) => Padding(
  padding: const EdgeInsets.symmetric(vertical: 6),
  child: Text(
    text,
    style: TextStyle(fontSize: 13, height: 1.5, color: Colors.grey.shade600),
  ),
);

Widget _emptyState(IconData icon, String text) => Padding(
  padding: const EdgeInsets.all(28),
  child: Center(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 52, color: Colors.grey.shade500),
        const SizedBox(height: 14),
        Text(
          text,
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 15, height: 1.5),
        ),
      ],
    ),
  ),
);

/// Glass segmented control (spring press, no ripple).
class _Segmented<T> extends StatelessWidget {
  const _Segmented({
    required this.options,
    required this.value,
    required this.onChanged,
  });
  final List<(T, String)> options;
  final T value;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: scheme.outlineVariant.withValues(alpha: 0.5)),
      ),
      child: Row(
        children: [
          for (final (v, label) in options)
            Expanded(
              child: PressScale(
                onTap: () => onChanged(v),
                child: AnimatedContainer(
                  duration: NLSpring.fast,
                  curve: NLSpring.move,
                  padding: const EdgeInsets.symmetric(vertical: 9),
                  decoration: BoxDecoration(
                    color: v == value
                        ? NLColors.accent(context)
                        : Colors.transparent,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    label,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontWeight: FontWeight.w600,
                      fontSize: 13,
                      color: v == value
                          ? Colors.white
                          : scheme.onSurface.withValues(alpha: 0.75),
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

Widget _switchRow({
  required IconData icon,
  required String title,
  required String subtitle,
  required bool value,
  required ValueChanged<bool> onChanged,
}) {
  return Padding(
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: Row(
      children: [
        Icon(icon, size: 22),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                subtitle,
                style: TextStyle(
                  fontSize: 12.5,
                  height: 1.4,
                  color: Colors.grey.shade600,
                ),
              ),
            ],
          ),
        ),
        Switch.adaptive(value: value, onChanged: onChanged),
      ],
    ),
  );
}

// ---------------------------------------------------------- offline pages --

/// Saved offline pages (PDF copies): open in the built-in viewer, open the
/// original, or delete file + metadata.
class OfflinePagesScreen extends StatelessWidget {
  const OfflinePagesScreen({super.key, required this.state});
  final BrowserState state;

  Future<void> _delete(BuildContext context, OfflinePage page) async {
    final ok = await confirmDialog(
      context,
      state,
      _l(
        state,
        'Delete this offline copy? The file will be removed.',
        'حذف هذه النسخة غير المتصلة؟ سيتم حذف الملف.',
      ),
    );
    if (!ok) return;
    try {
      final f = File(page.path);
      if (await f.exists()) await f.delete();
    } catch (_) {
      /* metadata removal below still applies */
    }
    state.removeOfflinePage(page);
    state.toast(_l(state, 'Offline copy deleted', 'تم حذف النسخة'));
  }

  void _open(BuildContext context, OfflinePage page) {
    if (page.path.toLowerCase().endsWith('.pdf')) {
      Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => PdfViewerScreen(
            state: state,
            path: page.path,
            title: page.title.isEmpty ? page.url : page.title,
            sourceUrl: page.url.isEmpty ? null : page.url,
          ),
        ),
      );
    } else {
      state.engine.openExternal(page.path).catchError((_) {
        state.toast(
          _l(state, 'Could not open this file', 'تعذّر فتح هذا الملف'),
        );
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return _V11Scaffold(
      state: state,
      title: _l(state, 'Offline pages', 'الصفحات غير المتصلة'),
      child: AnimatedBuilder(
        animation: state,
        builder: (context, _) {
          final pages = state.offlinePages;
          if (pages.isEmpty) {
            return _emptyState(
              Icons.cloud_off_outlined,
              _l(
                state,
                'No offline pages yet.\nUse “Save page offline” from the page menu and it will appear here.',
                'لا صفحات محفوظة بعد.\nاستخدم «حفظ الصفحة دون اتصال» من قائمة الصفحة وستظهر هنا.',
              ),
            );
          }
          return ListView(
            physics: listPhysics,
            padding: const EdgeInsets.all(16),
            children: [
              _note(
                _l(
                  state,
                  '${pages.length} saved • ${_fmtBytes(totalOfflineBytes(pages))} total',
                  '${pages.length} محفوظة • ${_fmtBytes(totalOfflineBytes(pages))} إجمالاً',
                ),
              ),
              for (final page in pages) ...[
                FeatureCard(
                  onTap: () => _open(context, page),
                  child: Row(
                    children: [
                      Icon(
                        page.path.toLowerCase().endsWith('.pdf')
                            ? Icons.picture_as_pdf_outlined
                            : Icons.description_outlined,
                        size: 30,
                        color: NLColors.accent(context),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              page.title.isEmpty ? page.url : page.title,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              page.url,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12.5,
                                color: Colors.grey.shade600,
                              ),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              '${_fmtBytes(page.sizeBytes)} • ${_fmtDate(page.savedAtMs)}',
                              style: TextStyle(
                                fontSize: 12.5,
                                color: Colors.grey.shade600,
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (page.url.isNotEmpty)
                        IconButton(
                          tooltip: _l(state, 'Open original', 'فتح الأصل'),
                          icon: const Icon(Icons.open_in_browser_outlined),
                          onPressed: () {
                            state.openTab(page.url);
                            Navigator.of(context).popUntil((r) => r.isFirst);
                          },
                        ),
                      IconButton(
                        tooltip: tr(state, 'delete'),
                        icon: const Icon(Icons.delete_outline),
                        onPressed: () => _delete(context, page),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 10),
              ],
            ],
          );
        },
      ),
    );
  }
}

// -------------------------------------------------------------- PDF viewer --

/// Built-in PDF viewer: native page rendering, lazy page list, pinch zoom,
/// page slider, print, save to Downloads, share/open the original page.
class PdfViewerScreen extends StatefulWidget {
  const PdfViewerScreen({
    super.key,
    required this.state,
    required this.path,
    required this.title,
    this.sourceUrl,
  });
  final BrowserState state;
  final String path;
  final String title;
  final String? sourceUrl;

  @override
  State<PdfViewerScreen> createState() => _PdfViewerScreenState();
}

class _PdfViewerScreenState extends State<PdfViewerScreen> {
  BrowserState get state => widget.state;
  final _pageCtrl = PageController();
  final Map<int, Future<Uint8List?>> _pageFutures = {};
  int _pageCount = 0;
  List<(double, double)> _sizes = const [];
  int _page = 0;
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _loadInfo();
  }

  @override
  void dispose() {
    _pageCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadInfo() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final info = await state.engine.pdfInfo(widget.path);
      final count = (info['pageCount'] as num?)?.toInt() ?? 0;
      final pages = (info['pages'] as List? ?? const [])
          .whereType<Map>()
          .map(
            (m) => (
              (m['width'] as num?)?.toDouble() ?? 595,
              (m['height'] as num?)?.toDouble() ?? 842,
            ),
          )
          .toList();
      if (!mounted) return;
      setState(() {
        _pageCount = count;
        _sizes = pages;
        _loading = false;
        if (count == 0) {
          _error = _l(
            state,
            'This PDF has no readable pages.',
            'لا صفحات قابلة للقراءة في هذا الملف.',
          );
        }
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = _l(
          state,
          'Could not open this PDF file.',
          'تعذّر فتح ملف PDF هذا.',
        );
      });
    }
  }

  Future<Uint8List?> _render(int index) => _pageFutures.putIfAbsent(
    index,
    () => state.engine
        .renderPdfPage(widget.path, index: index, width: 1400)
        .catchError((_) => null),
  );

  void _goTo(int page) {
    if (_pageCount == 0) return;
    final target = page.clamp(0, _pageCount - 1);
    _pageCtrl.animateToPage(
      target,
      duration: NLSpring.normal,
      curve: NLSpring.move,
    );
  }

  Future<void> _print() async {
    try {
      final ok = await state.engine.printPdf(widget.path, title: widget.title);
      if (!ok) {
        state.toast(
          _l(
            state,
            'Printing is not available right now',
            'الطباعة غير متاحة حالياً',
          ),
        );
      }
    } catch (_) {
      state.toast(tr(state, 'failed'));
    }
  }

  Future<void> _saveToDownloads() async {
    final name = widget.path.split('/').last;
    try {
      final saved = await state.engine.saveToDownloads(
        widget.path,
        name.isEmpty ? 'netline-page.pdf' : name,
      );
      state.toast(
        saved != null
            ? _l(state, 'Saved to Downloads', 'تم الحفظ في التنزيلات')
            : tr(state, 'failed'),
      );
    } catch (_) {
      state.toast(tr(state, 'failed'));
    }
  }

  @override
  Widget build(BuildContext context) {
    final source = widget.sourceUrl;
    return _V11Scaffold(
      state: state,
      title: widget.title,
      actions: [
        IconButton(
          tooltip: _l(state, 'Print', 'طباعة'),
          icon: const Icon(Icons.print_outlined),
          onPressed: _pageCount == 0 ? null : _print,
        ),
        IconButton(
          tooltip: _l(state, 'Save to Downloads', 'حفظ في التنزيلات'),
          icon: const Icon(Icons.download_outlined),
          onPressed: _saveToDownloads,
        ),
        if (source != null && source.isNotEmpty) ...[
          IconButton(
            tooltip: _l(state, 'Share original link', 'مشاركة الرابط الأصلي'),
            icon: const Icon(Icons.share_outlined),
            onPressed: () => state.engine.shareText(source).catchError((_) {}),
          ),
          IconButton(
            tooltip: _l(state, 'Open original', 'فتح الأصل'),
            icon: const Icon(Icons.open_in_browser_outlined),
            onPressed: () {
              state.openTab(source);
              Navigator.of(context).popUntil((r) => r.isFirst);
            },
          ),
        ],
      ],
      child: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
          ? Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _emptyState(Icons.picture_as_pdf_outlined, _error!),
                  FeatureButton(
                    label: tr(state, 'retry'),
                    icon: Icons.refresh,
                    onPressed: _loadInfo,
                  ),
                ],
              ),
            )
          : Column(
              children: [
                Expanded(
                  child: PageView.builder(
                    controller: _pageCtrl,
                    itemCount: _pageCount,
                    onPageChanged: (i) => setState(() => _page = i),
                    itemBuilder: (context, index) {
                      final (w, h) = index < _sizes.length
                          ? _sizes[index]
                          : (595.0, 842.0);
                      return InteractiveViewer(
                        minScale: 1,
                        maxScale: 5,
                        child: Center(
                          child: AspectRatio(
                            aspectRatio: w / h,
                            child: FutureBuilder<Uint8List?>(
                              future: _render(index),
                              builder: (context, snap) {
                                if (snap.connectionState !=
                                    ConnectionState.done) {
                                  return const Center(
                                    child: CircularProgressIndicator(),
                                  );
                                }
                                final bytes = snap.data;
                                if (bytes == null || bytes.isEmpty) {
                                  return Center(
                                    child: Column(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Text(
                                          _l(
                                            state,
                                            'This page could not be rendered.',
                                            'تعذّر عرض هذه الصفحة.',
                                          ),
                                        ),
                                        const SizedBox(height: 10),
                                        FeatureButton(
                                          label: tr(state, 'retry'),
                                          icon: Icons.refresh,
                                          onPressed: () => setState(
                                            () => _pageFutures.remove(index),
                                          ),
                                        ),
                                      ],
                                    ),
                                  );
                                }
                                return Image.memory(
                                  bytes,
                                  fit: BoxFit.contain,
                                  gaplessPlayback: true,
                                );
                              },
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 4, 12, 10),
                  child: Row(
                    children: [
                      IconButton(
                        tooltip: _l(state, 'Previous page', 'الصفحة السابقة'),
                        icon: Icon(
                          state.rtl ? Icons.chevron_right : Icons.chevron_left,
                        ),
                        onPressed: _page <= 0 ? null : () => _goTo(_page - 1),
                      ),
                      Expanded(
                        child: Slider(
                          value: (_page + 1).toDouble(),
                          min: 1,
                          max: _pageCount.toDouble(),
                          divisions: _pageCount > 1 ? _pageCount - 1 : null,
                          label: '${_page + 1}',
                          onChanged: _pageCount > 1
                              ? (v) => _goTo(v.round() - 1)
                              : null,
                        ),
                      ),
                      Text(
                        '${_page + 1} / $_pageCount',
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                      IconButton(
                        tooltip: _l(state, 'Next page', 'الصفحة التالية'),
                        icon: Icon(
                          state.rtl ? Icons.chevron_left : Icons.chevron_right,
                        ),
                        onPressed: _page >= _pageCount - 1
                            ? null
                            : () => _goTo(_page + 1),
                      ),
                    ],
                  ),
                ),
              ],
            ),
    );
  }
}

// -------------------------------------------------------- site permissions --

const _permissionIds = [
  'camera',
  'microphone',
  'geolocation',
  'notifications',
  'autoplay',
];

String _permissionLabel(BrowserState s, String id) => switch (id) {
  'camera' => _l(s, 'Camera', 'الكاميرا'),
  'microphone' => _l(s, 'Microphone', 'الميكروفون'),
  'geolocation' => _l(s, 'Location', 'الموقع'),
  'notifications' => _l(s, 'Notifications', 'الإشعارات'),
  'autoplay' => _l(s, 'Autoplay', 'التشغيل التلقائي'),
  _ => id,
};

IconData _permissionIcon(String id) => switch (id) {
  'camera' => Icons.videocam_outlined,
  'microphone' => Icons.mic_outlined,
  'geolocation' => Icons.location_on_outlined,
  'notifications' => Icons.notifications_outlined,
  'autoplay' => Icons.play_circle_outline,
  _ => Icons.shield_outlined,
};

/// Per-site permission decisions (camera / microphone / location /
/// notifications / autoplay) stored by the engine, plus the global autoplay
/// default. “Ask” removes the stored decision.
class SitePermissionsScreen extends StatefulWidget {
  const SitePermissionsScreen({super.key, required this.state});
  final BrowserState state;
  @override
  State<SitePermissionsScreen> createState() => _SitePermissionsScreenState();
}

class _SitePermissionsScreenState extends State<SitePermissionsScreen> {
  BrowserState get state => widget.state;
  final _hostCtrl = TextEditingController();
  List<Map<String, dynamic>> _entries = [];
  bool _loading = true;
  bool _busy = false;
  String? _error;
  String _newPermission = 'camera';
  String _newDecision = 'deny'; // allow | deny | ask

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _hostCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final result = await state.engine.sitePermissions();
      final entries = (result['entries'] as List? ?? const [])
          .whereType<Map>()
          .map((m) => m.map((k, v) => MapEntry(k.toString(), v)))
          .toList();
      if (!mounted) return;
      setState(() {
        _entries = entries;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = _l(
          state,
          'Could not read site permissions.',
          'تعذّرت قراءة أذونات المواقع.',
        );
      });
    }
  }

  Future<void> _setDecision(
    String host,
    String permission,
    String decision,
  ) async {
    setState(() => _busy = true);
    try {
      await state.engine.setSitePermission(
        host,
        permission,
        decision == 'ask' ? null : decision,
      );
      if (permission == 'autoplay' && decision != 'ask') {
        // Keep the shield-side site rule in sync with the engine decision.
        await state.setSiteRule(host, 'autoplay', decision == 'allow');
      }
      await _load();
    } catch (_) {
      state.toast(tr(state, 'failed'));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _add() async {
    final host = _hostOnly(_hostCtrl.text);
    if (host.isEmpty || (!host.contains('.') && host != 'localhost')) {
      state.toast(
        _l(
          state,
          'Enter a site address like example.com',
          'أدخل عنوان موقع مثل example.com',
        ),
      );
      return;
    }
    await _setDecision(host, _newPermission, _newDecision);
    if (mounted) {
      _hostCtrl.clear();
      state.toast(_l(state, 'Permission saved', 'تم حفظ الإذن'));
    }
  }

  Future<void> _clearAll() async {
    final ok = await confirmDialog(
      context,
      state,
      _l(
        state,
        'Clear every saved site permission? Sites will ask again.',
        'مسح كل أذونات المواقع المحفوظة؟ ستطلب المواقع الإذن من جديد.',
      ),
    );
    if (!ok) return;
    setState(() => _busy = true);
    try {
      await state.engine.clearSitePermissions();
      await _load();
      state.toast(_l(state, 'Site permissions cleared', 'تم مسح الأذونات'));
    } catch (_) {
      state.toast(tr(state, 'failed'));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _decisionSegmented(String host, String permission, String current) {
    return _Segmented<String>(
      options: [
        ('allow', _l(state, 'Allow', 'سماح')),
        ('ask', _l(state, 'Ask', 'سؤال')),
        ('deny', _l(state, 'Deny', 'منع')),
      ],
      value: current,
      onChanged: _busy ? (_) {} : (v) => _setDecision(host, permission, v),
    );
  }

  @override
  Widget build(BuildContext context) {
    final hosts = <String, List<Map<String, dynamic>>>{};
    for (final e in _entries) {
      hosts.putIfAbsent(e['host']?.toString() ?? '', () => []).add(e);
    }
    return _V11Scaffold(
      state: state,
      title: _l(state, 'Site permissions', 'أذونات المواقع'),
      actions: [
        IconButton(
          tooltip: tr(state, 'refresh'),
          icon: const Icon(Icons.refresh),
          onPressed: _busy ? null : _load,
        ),
      ],
      child: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              physics: listPhysics,
              padding: const EdgeInsets.all(16),
              children: [
                FeatureCard(
                  child: AnimatedBuilder(
                    animation: state,
                    builder: (context, _) => _switchRow(
                      icon: Icons.play_circle_outline,
                      title: _l(
                        state,
                        'Autoplay by default',
                        'التشغيل التلقائي افتراضياً',
                      ),
                      subtitle: _l(
                        state,
                        'When off, sites cannot start video/audio with sound until you tap play. A per-site rule below wins over this.',
                        'عند الإيقاف لا تستطيع المواقع تشغيل فيديو/صوت بصوت حتى تضغط تشغيل. قاعدة الموقع بالأسفل تتغلّب على هذا.',
                      ),
                      value: state.autoplayDefault,
                      onChanged: (v) => state.setAutoplayDefault(v),
                    ),
                  ),
                ),
                const SizedBox(height: 18),
                _sectionTitle(
                  _l(state, 'Add a site rule', 'إضافة قاعدة لموقع'),
                ),
                FeatureCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      TextField(
                        controller: _hostCtrl,
                        keyboardType: TextInputType.url,
                        autocorrect: false,
                        decoration: InputDecoration(
                          labelText: _l(
                            state,
                            'Site (example.com)',
                            'الموقع (example.com)',
                          ),
                          prefixIcon: const Icon(Icons.language_outlined),
                        ),
                      ),
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          for (final id in _permissionIds)
                            ChoiceChip(
                              avatar: Icon(_permissionIcon(id), size: 16),
                              label: Text(_permissionLabel(state, id)),
                              selected: _newPermission == id,
                              onSelected: (_) =>
                                  setState(() => _newPermission = id),
                            ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      _Segmented<String>(
                        options: [
                          ('allow', _l(state, 'Allow', 'سماح')),
                          ('ask', _l(state, 'Ask', 'سؤال')),
                          ('deny', _l(state, 'Deny', 'منع')),
                        ],
                        value: _newDecision,
                        onChanged: (v) => setState(() => _newDecision = v),
                      ),
                      const SizedBox(height: 12),
                      FeatureButton(
                        label: _l(state, 'Save rule', 'حفظ القاعدة'),
                        icon: Icons.save_outlined,
                        onPressed: _busy ? null : _add,
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 18),
                _sectionTitle(
                  _l(state, 'Saved decisions', 'القرارات المحفوظة'),
                ),
                if (_error != null) ...[
                  _note(_error!),
                  FeatureButton(
                    label: tr(state, 'retry'),
                    icon: Icons.refresh,
                    onPressed: _load,
                  ),
                ] else if (hosts.isEmpty)
                  _emptyState(
                    Icons.shield_outlined,
                    _l(
                      state,
                      'No saved decisions yet. Sites will ask before using camera, microphone, location or notifications.',
                      'لا قرارات محفوظة بعد. ستطلب المواقع الإذن قبل استخدام الكاميرا أو الميكروفون أو الموقع أو الإشعارات.',
                    ),
                  )
                else
                  for (final host in hosts.keys) ...[
                    FeatureCard(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(
                            host,
                            style: const TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 8),
                          for (final e in hosts[host]!) ...[
                            Row(
                              children: [
                                Icon(
                                  _permissionIcon(
                                    e['permission']?.toString() ?? '',
                                  ),
                                  size: 20,
                                ),
                                const SizedBox(width: 8),
                                Text(
                                  _permissionLabel(
                                    state,
                                    e['permission']?.toString() ?? '',
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 6),
                            _decisionSegmented(
                              host,
                              e['permission']?.toString() ?? '',
                              e['decision']?.toString() ?? 'ask',
                            ),
                            const SizedBox(height: 10),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(height: 10),
                  ],
                _note(
                  _l(
                    state,
                    'A rule for a domain also applies to its subdomains (a rule for example.com covers www.example.com). “Ask” deletes the saved decision.',
                    'قاعدة النطاق تنطبق أيضاً على نطاقاته الفرعية (قاعدة example.com تشمل www.example.com). «سؤال» يحذف القرار المحفوظ.',
                  ),
                ),
                if (_entries.isNotEmpty)
                  FeatureButton(
                    label: _l(
                      state,
                      'Clear all site permissions',
                      'مسح كل أذونات المواقع',
                    ),
                    icon: Icons.delete_sweep_outlined,
                    filled: false,
                    onPressed: _busy ? null : _clearAll,
                  ),
              ],
            ),
    );
  }
}

// -------------------------------------------------------------- import data --

/// Import bookmarks (Netscape HTML export) and passwords (Chrome/Firefox CSV
/// or JSON) with a count-only preview before merging. Password values are
/// never displayed; merging into the encrypted vault needs biometric auth.
class ImportDataScreen extends StatefulWidget {
  const ImportDataScreen({super.key, required this.state});
  final BrowserState state;
  @override
  State<ImportDataScreen> createState() => _ImportDataScreenState();
}

class _ImportDataScreenState extends State<ImportDataScreen> {
  BrowserState get state => widget.state;
  bool _busy = false;
  List<ImportedBookmark>? _bookmarkPreview;
  String _bookmarkResult = '';
  PasswordImportResult? _passwordPreview;
  String _passwordResult = '';

  Future<String?> _pickAndRead(String mime) async {
    final path = await state.engine.pickFile(mime: mime);
    if (path == null || path.isEmpty) return null;
    final bytes = await File(path).readAsBytes();
    return utf8.decode(bytes, allowMalformed: true);
  }

  Future<void> _pickBookmarks() async {
    setState(() => _busy = true);
    try {
      final content = await _pickAndRead('text/html');
      if (content == null) return;
      final parsed = parseNetscapeBookmarks(content, dedupe: true);
      if (!mounted) return;
      setState(() {
        _bookmarkPreview = parsed;
        _bookmarkResult = parsed.isEmpty
            ? _l(
                state,
                'No bookmarks found in that file. Export bookmarks as HTML from Chrome/Firefox and try again.',
                'لم يتم العثور على إشارات مرجعية في هذا الملف. صدّر الإشارات بصيغة HTML من كروم/فايرفوكس وحاول مجدداً.',
              )
            : '';
      });
    } catch (_) {
      state.toast(_l(state, 'Could not read that file', 'تعذّرت قراءة الملف'));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _mergeBookmarks() async {
    final preview = _bookmarkPreview;
    if (preview == null || preview.isEmpty) return;
    setState(() => _busy = true);
    try {
      final existing = state.bookmarks.map((b) => b.url).toSet();
      var added = 0;
      var skipped = 0;
      final fresh = <Bookmark>[];
      for (final b in preview) {
        if (!existing.add(b.url)) {
          skipped++;
          continue;
        }
        fresh.add(
          Bookmark(title: b.title.isEmpty ? b.url : b.title, url: b.url),
        );
        added++;
      }
      state.bookmarks = [...fresh, ...state.bookmarks];
      await state.saveAll();
      if (!mounted) return;
      setState(() {
        _bookmarkPreview = null;
        _bookmarkResult = _l(
          state,
          'Imported $added bookmarks ($skipped duplicates skipped).',
          'تم استيراد $added إشارة مرجعية (تم تخطي $skipped مكررة).',
        );
      });
      state.toast(_l(state, 'Bookmarks imported', 'تم استيراد الإشارات'));
    } catch (_) {
      state.toast(tr(state, 'failed'));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pickPasswords() async {
    setState(() => _busy = true);
    try {
      final content = await _pickAndRead('*/*');
      if (content == null) return;
      final parsed = parsePasswordImport(content);
      if (!mounted) return;
      setState(() {
        _passwordPreview = parsed;
        _passwordResult = parsed.credentials.isEmpty
            ? _l(
                state,
                'No logins found in that file. Use a Chrome/Firefox password CSV export or a JSON export.',
                'لم يتم العثور على حسابات في هذا الملف. استخدم تصدير كلمات مرور CSV من كروم/فايرفوكس أو تصدير JSON.',
              )
            : '';
      });
    } catch (_) {
      state.toast(_l(state, 'Could not read that file', 'تعذّرت قراءة الملف'));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _credentialHost(ImportedCredential c) {
    final h = hostOf(c.url);
    return (h.isNotEmpty ? h : _hostOnly(c.url)).toLowerCase();
  }

  Future<void> _mergePasswords() async {
    final preview = _passwordPreview;
    if (preview == null || preview.credentials.isEmpty) return;
    setState(() => _busy = true);
    try {
      final ok = await state.engine.biometricAuth(
        _l(state, 'Import passwords', 'استيراد كلمات المرور'),
      );
      if (!ok) {
        state.toast(
          _l(
            state,
            'Authentication cancelled — nothing imported',
            'تم إلغاء التحقق — لم يُستورد شيء',
          ),
        );
        return;
      }
      final vault = await storeGetSecretList(state, _vaultKey);
      final existing = vault
          .map(
            (e) =>
                '${(e['host'] ?? '').toString().toLowerCase()}|${(e['username'] ?? '').toString().toLowerCase()}',
          )
          .toSet();
      var added = 0;
      var skipped = 0;
      final now = DateTime.now().millisecondsSinceEpoch;
      final fresh = <Map<String, dynamic>>[];
      for (final c in preview.credentials) {
        final host = _credentialHost(c);
        if (host.isEmpty || c.password.isEmpty) {
          skipped++;
          continue;
        }
        if (!existing.add('$host|${c.username.toLowerCase()}')) {
          skipped++;
          continue;
        }
        fresh.add({
          'host': host,
          'username': c.username,
          'password': c.password,
          'updated': now,
        });
        added++;
      }
      await storeSetSecretList(state, _vaultKey, [...fresh, ...vault]);
      if (!mounted) return;
      setState(() {
        _passwordPreview = null; // drop plain passwords from memory
        _passwordResult = _l(
          state,
          'Imported $added logins into the encrypted vault ($skipped duplicates/incomplete skipped). Delete the export file now — it contains plain passwords.',
          'تم استيراد $added حساباً إلى الخزنة المشفّرة (تم تخطي $skipped مكرر/ناقص). احذف ملف التصدير الآن — يحتوي كلمات مرور مكشوفة.',
        );
      });
      state.toast(_l(state, 'Passwords imported', 'تم استيراد كلمات المرور'));
    } catch (_) {
      state.toast(tr(state, 'failed'));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final bm = _bookmarkPreview;
    final bmNew = bm == null
        ? 0
        : bm.where((b) => !state.isBookmarked(b.url)).length;
    final bmFolders =
        bm?.map((b) => b.folder).where((f) => f.isNotEmpty).toSet().length ?? 0;
    final pw = _passwordPreview;
    final pwHosts = pw == null
        ? const <String>{}
        : pw.credentials
              .map(_credentialHost)
              .where((h) => h.isNotEmpty)
              .toSet();
    return _V11Scaffold(
      state: state,
      title: _l(state, 'Import data', 'استيراد البيانات'),
      child: ListView(
        physics: listPhysics,
        padding: const EdgeInsets.all(16),
        children: [
          _sectionTitle(_l(state, 'Bookmarks', 'الإشارات المرجعية')),
          FeatureCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _note(
                  _l(
                    state,
                    'Pick a bookmarks HTML export from Chrome or Firefox. Duplicates of bookmarks you already have are skipped; folders are flattened (Netline bookmarks have no folders).',
                    'اختر ملف تصدير إشارات HTML من كروم أو فايرفوكس. يتم تخطي المكرر مما لديك؛ والمجلدات تُدمج بدون مجلدات (إشارات Netline بلا مجلدات).',
                  ),
                ),
                FeatureButton(
                  label: _l(
                    state,
                    'Choose bookmarks file (HTML)',
                    'اختيار ملف الإشارات (HTML)',
                  ),
                  icon: Icons.bookmarks_outlined,
                  filled: false,
                  onPressed: _busy ? null : _pickBookmarks,
                ),
                if (bm != null && bm.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Text(
                    _l(
                      state,
                      'Found ${bm.length} bookmarks • $bmNew new • ${bm.length - bmNew} already saved${bmFolders > 0 ? ' • in $bmFolders folders' : ''}',
                      'تم العثور على ${bm.length} إشارة • $bmNew جديدة • ${bm.length - bmNew} محفوظة أصلاً${bmFolders > 0 ? ' • في $bmFolders مجلد' : ''}',
                    ),
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 6),
                  for (final b in bm.take(5))
                    Text(
                      '• ${b.title}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13,
                        color: Colors.grey.shade700,
                      ),
                    ),
                  if (bm.length > 5)
                    Text(
                      '… +${bm.length - 5}',
                      style: TextStyle(
                        fontSize: 13,
                        color: Colors.grey.shade700,
                      ),
                    ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: FeatureButton(
                          label: _l(
                            state,
                            'Import $bmNew bookmarks',
                            'استيراد $bmNew إشارة',
                          ),
                          icon: Icons.download_done_outlined,
                          onPressed: _busy || bmNew == 0
                              ? null
                              : _mergeBookmarks,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: FeatureButton(
                          label: tr(state, 'cancel'),
                          filled: false,
                          onPressed: _busy
                              ? null
                              : () => setState(() => _bookmarkPreview = null),
                        ),
                      ),
                    ],
                  ),
                  if (bmNew == 0)
                    _note(
                      _l(
                        state,
                        'Everything in this file is already saved.',
                        'كل ما في هذا الملف محفوظ أصلاً.',
                      ),
                    ),
                ],
                if (_bookmarkResult.isNotEmpty) _note(_bookmarkResult),
              ],
            ),
          ),
          const SizedBox(height: 20),
          _sectionTitle(_l(state, 'Passwords', 'كلمات المرور')),
          FeatureCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _note(
                  _l(
                    state,
                    'Pick a password export (Chrome/Firefox CSV or JSON). The preview shows counts and sites only — passwords are never displayed. Merging asks for fingerprint/face first and stores everything in the encrypted vault.',
                    'اختر ملف تصدير كلمات المرور (CSV من كروم/فايرفوكس أو JSON). المعاينة تعرض الأعداد والمواقع فقط — كلمات المرور لا تُعرض أبداً. الدمج يطلب البصمة/الوجه أولاً ويحفظ كل شيء في الخزنة المشفّرة.',
                  ),
                ),
                FeatureButton(
                  label: _l(
                    state,
                    'Choose passwords file (CSV/JSON)',
                    'اختيار ملف كلمات المرور (CSV/JSON)',
                  ),
                  icon: Icons.key_outlined,
                  filled: false,
                  onPressed: _busy ? null : _pickPasswords,
                ),
                if (pw != null && pw.credentials.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Text(
                    _l(
                      state,
                      'Found ${pw.credentials.length} logins for ${pwHosts.length} sites${pw.skipped > 0 ? ' • ${pw.skipped} incomplete rows skipped' : ''}',
                      'تم العثور على ${pw.credentials.length} حساباً لـ ${pwHosts.length} موقع${pw.skipped > 0 ? ' • تم تخطي ${pw.skipped} صف ناقص' : ''}',
                    ),
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 6),
                  for (final h in pwHosts.take(6))
                    Text(
                      '• $h',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13,
                        color: Colors.grey.shade700,
                      ),
                    ),
                  if (pwHosts.length > 6)
                    Text(
                      '… +${pwHosts.length - 6}',
                      style: TextStyle(
                        fontSize: 13,
                        color: Colors.grey.shade700,
                      ),
                    ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: FeatureButton(
                          label: _l(
                            state,
                            'Import into vault',
                            'الاستيراد إلى الخزنة',
                          ),
                          icon: Icons.fingerprint,
                          onPressed: _busy ? null : _mergePasswords,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: FeatureButton(
                          label: tr(state, 'cancel'),
                          filled: false,
                          onPressed: _busy
                              ? null
                              : () => setState(() => _passwordPreview = null),
                        ),
                      ),
                    ],
                  ),
                ],
                if (_passwordResult.isNotEmpty) _note(_passwordResult),
              ],
            ),
          ),
          if (_busy) ...[
            const SizedBox(height: 16),
            const Center(child: CircularProgressIndicator()),
          ],
        ],
      ),
    );
  }
}

// ------------------------------------------------------- send / receive tab --

/// Send the current tab to another device as an encrypted payload protected
/// by a short pairing code (copy/share; the receiving side pastes or scans),
/// and receive tabs / URLs / VPN configs by paste or QR scan.
class SendReceiveTabScreen extends StatefulWidget {
  const SendReceiveTabScreen({super.key, required this.state});
  final BrowserState state;
  @override
  State<SendReceiveTabScreen> createState() => _SendReceiveTabScreenState();
}

class _SendReceiveTabScreenState extends State<SendReceiveTabScreen> {
  BrowserState get state => widget.state;
  final _sendCodeCtrl = TextEditingController();
  final _receiveCodeCtrl = TextEditingController();
  final _receiveCtrl = TextEditingController();
  String _payload = '';
  bool _busy = false;

  @override
  void dispose() {
    _sendCodeCtrl.dispose();
    _receiveCodeCtrl.dispose();
    _receiveCtrl.dispose();
    super.dispose();
  }

  String _generateCode() {
    const alphabet = 'ABCDEFGHJKMNPQRSTUVWXYZ23456789';
    final rnd = Random.secure();
    final chars = List.generate(
      8,
      (_) => alphabet[rnd.nextInt(alphabet.length)],
    );
    return '${chars.sublist(0, 4).join()}-${chars.sublist(4).join()}';
  }

  void _encode() {
    final tab = state.active;
    final code = _sendCodeCtrl.text.trim();
    if (tab.isBlank) {
      state.toast(
        _l(
          state,
          'Open a page first, then send its tab',
          'افتح صفحة أولاً ثم أرسل تبويبها',
        ),
      );
      return;
    }
    if (code.replaceAll(RegExp(r'[\s\-]'), '').length < 4) {
      state.toast(
        _l(
          state,
          'Enter a pairing code of at least 4 characters',
          'أدخل رمز اقتران من 4 أحرف على الأقل',
        ),
      );
      return;
    }
    try {
      setState(() {
        _payload = encodeTabPayload(
          url: tab.url,
          title: tab.title,
          pairingCode: code,
        );
      });
    } catch (_) {
      state.toast(tr(state, 'failed'));
    }
  }

  Future<void> _paste() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text?.trim() ?? '';
    if (text.isEmpty) {
      state.toast(_l(state, 'Clipboard is empty', 'الحافظة فارغة'));
      return;
    }
    setState(() => _receiveCtrl.text = text);
  }

  Future<void> _scan() async {
    setState(() => _busy = true);
    try {
      final scanned = await state.engine.scanQr();
      if (scanned == null || scanned.trim().isEmpty) {
        state.toast(_l(state, 'Scan cancelled', 'تم إلغاء المسح'));
        return;
      }
      // VPN configs are handled immediately and never shown/stored here.
      if (classifyQrPayload(scanned).kind == QrPayloadKind.vpnConfig) {
        await _handle(scanned);
        return;
      }
      setState(() => _receiveCtrl.text = scanned.trim());
    } catch (_) {
      state.toast(
        _l(
          state,
          'QR scanning is not available right now',
          'مسح QR غير متاح حالياً',
        ),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _handle(String raw) async {
    final payload = classifyQrPayload(raw);
    switch (payload.kind) {
      case QrPayloadKind.tabPayload:
        final code = _receiveCodeCtrl.text.trim();
        if (code.isEmpty) {
          state.toast(
            _l(
              state,
              'Enter the pairing code from the other device',
              'أدخل رمز الاقتران من الجهاز الآخر',
            ),
          );
          return;
        }
        try {
          final tab = decodeTabPayload(payload.value, code);
          state.openTab(tab.url);
          state.toast(_l(state, 'Tab received', 'تم استلام التبويب'));
          if (mounted) Navigator.of(context).popUntil((r) => r.isFirst);
        } on FormatException {
          state.toast(
            _l(
              state,
              'Wrong pairing code or damaged payload',
              'رمز الاقتران غير صحيح أو الحمولة تالفة',
            ),
          );
        }
      case QrPayloadKind.url:
        state.openTab(payload.value);
        if (mounted) Navigator.of(context).popUntil((r) => r.isFirst);
      case QrPayloadKind.vpnConfig:
        await Clipboard.setData(ClipboardData(text: payload.value));
        _receiveCtrl.clear();
        state.toast(
          _l(
            state,
            '${(payload.vpnScheme ?? 'VPN').toUpperCase()} config copied — paste it in the VPN screen. It was not stored.',
            'تم نسخ إعداد ${(payload.vpnScheme ?? 'VPN').toUpperCase()} — الصقه في شاشة VPN. لم يتم حفظه.',
          ),
        );
      case QrPayloadKind.text:
        state.toast(
          _l(
            state,
            'That is not a tab, link or VPN config',
            'هذا ليس تبويباً ولا رابطاً ولا إعداد VPN',
          ),
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    return _V11Scaffold(
      state: state,
      title: _l(state, 'Send / receive tab', 'إرسال / استلام تبويب'),
      child: AnimatedBuilder(
        animation: state,
        builder: (context, _) {
          final tab = state.active;
          return ListView(
            physics: listPhysics,
            padding: const EdgeInsets.all(16),
            children: [
              _sectionTitle(
                _l(state, 'Send current tab', 'إرسال التبويب الحالي'),
              ),
              FeatureCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      tab.isBlank
                          ? _l(
                              state,
                              'No page open in the current tab',
                              'لا صفحة مفتوحة في التبويب الحالي',
                            )
                          : (tab.title.isEmpty ? tab.url : tab.title),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    if (!tab.isBlank) ...[
                      const SizedBox(height: 3),
                      Text(
                        tab.url,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12.5,
                          color: Colors.grey.shade600,
                        ),
                      ),
                    ],
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _sendCodeCtrl,
                            autocorrect: false,
                            textCapitalization: TextCapitalization.characters,
                            decoration: InputDecoration(
                              labelText: _l(
                                state,
                                'Pairing code',
                                'رمز الاقتران',
                              ),
                              hintText: 'ABCD-2345',
                              prefixIcon: const Icon(Icons.pin_outlined),
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        FeatureButton(
                          label: _l(state, 'Generate', 'توليد'),
                          icon: Icons.casino_outlined,
                          filled: false,
                          onPressed: () => setState(
                            () => _sendCodeCtrl.text = _generateCode(),
                          ),
                        ),
                      ],
                    ),
                    _note(
                      _l(
                        state,
                        'Share the code with the other device separately (say it, don’t send it with the payload). The payload below is encrypted with this code.',
                        'شارك الرمز مع الجهاز الآخر بشكل منفصل (قُله، ولا ترسله مع الحمولة). الحمولة بالأسفل مشفّرة بهذا الرمز.',
                      ),
                    ),
                    FeatureButton(
                      label: _l(
                        state,
                        'Create encrypted payload',
                        'إنشاء الحمولة المشفّرة',
                      ),
                      icon: Icons.lock_outline,
                      onPressed: tab.isBlank ? null : _encode,
                    ),
                    if (_payload.isNotEmpty) ...[
                      const SizedBox(height: 12),
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: Theme.of(context)
                              .colorScheme
                              .surfaceContainerHighest
                              .withValues(alpha: 0.5),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: SelectableText(
                          _payload,
                          style: const TextStyle(
                            fontFamily: 'monospace',
                            fontSize: 12,
                          ),
                        ),
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Expanded(
                            child: FeatureButton(
                              label: tr(state, 'copy'),
                              icon: Icons.copy_outlined,
                              onPressed: () => copyText(state, _payload),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: FeatureButton(
                              label: _l(state, 'Share', 'مشاركة'),
                              icon: Icons.share_outlined,
                              filled: false,
                              onPressed: () => state.engine
                                  .shareText(_payload)
                                  .catchError((_) {}),
                            ),
                          ),
                        ],
                      ),
                      _note(
                        _l(
                          state,
                          'On the other device open “Send / receive tab”, paste this payload and type the same pairing code. (Netline does not draw QR codes yet, so copy/share is the way.)',
                          'على الجهاز الآخر افتح «إرسال / استلام تبويب» والصق هذه الحمولة واكتب رمز الاقتران نفسه. (Netline لا يرسم رموز QR بعد، فالنسخ/المشاركة هو الطريق.)',
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 20),
              _sectionTitle(_l(state, 'Receive', 'استلام')),
              FeatureCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    TextField(
                      controller: _receiveCtrl,
                      minLines: 2,
                      maxLines: 4,
                      autocorrect: false,
                      decoration: InputDecoration(
                        labelText: _l(
                          state,
                          'Payload, link or VPN config',
                          'حمولة أو رابط أو إعداد VPN',
                        ),
                        prefixIcon: const Icon(Icons.move_to_inbox_outlined),
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: _receiveCodeCtrl,
                      autocorrect: false,
                      textCapitalization: TextCapitalization.characters,
                      decoration: InputDecoration(
                        labelText: _l(
                          state,
                          'Pairing code (for tabs)',
                          'رمز الاقتران (للتبويبات)',
                        ),
                        hintText: 'ABCD-2345',
                        prefixIcon: const Icon(Icons.pin_outlined),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: FeatureButton(
                            label: _l(state, 'Paste', 'لصق'),
                            icon: Icons.content_paste_outlined,
                            filled: false,
                            onPressed: _busy ? null : _paste,
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: FeatureButton(
                            label: _l(state, 'Scan QR', 'مسح QR'),
                            icon: Icons.qr_code_scanner_outlined,
                            filled: false,
                            onPressed: _busy ? null : _scan,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    FeatureButton(
                      label: _l(state, 'Open received', 'فتح المستلَم'),
                      icon: Icons.open_in_browser_outlined,
                      onPressed: _busy
                          ? null
                          : () => _handle(_receiveCtrl.text),
                    ),
                    _note(
                      _l(
                        state,
                        'Links open in a new tab. VPN configs (vmess/vless/trojan/ss) are only copied for the VPN screen — never stored here.',
                        'الروابط تُفتح في تبويب جديد. إعدادات VPN (vmess/vless/trojan/ss) تُنسخ فقط لشاشة VPN — لا تُحفظ هنا أبداً.',
                      ),
                    ),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

// ----------------------------------------------------------------- autofill --

/// Settings tile for Android system autofill; opens [AutofillScreen].
class AutofillSettingsTile extends StatefulWidget {
  const AutofillSettingsTile({super.key, required this.state});
  final BrowserState state;
  @override
  State<AutofillSettingsTile> createState() => _AutofillSettingsTileState();
}

class _AutofillSettingsTileState extends State<AutofillSettingsTile> {
  BrowserState get state => widget.state;
  Map<String, dynamic>? _status;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final s = await state.engine.autofillStatus();
      if (mounted) setState(() => _status = s);
    } catch (_) {
      if (mounted) setState(() => _status = const {});
    }
  }

  @override
  Widget build(BuildContext context) {
    final supported = _status?['supported'] == true;
    final enabled = _status?['enabled'] == true;
    final subtitle = _status == null
        ? tr(state, 'loading')
        : !supported
        ? _l(state, 'Not supported on this device', 'غير مدعوم على هذا الجهاز')
        : enabled
        ? _l(
            state,
            'A system autofill service is on',
            'خدمة ملء تلقائي للنظام مفعّلة',
          )
        : _l(
            state,
            'No system autofill service chosen yet',
            'لم تُختر خدمة ملء تلقائي للنظام بعد',
          );
    return FeatureCard(
      onTap: () async {
        await Navigator.of(
          context,
        ).push(MaterialPageRoute(builder: (_) => AutofillScreen(state: state)));
        _load();
      },
      child: Row(
        children: [
          const Icon(Icons.password_outlined, size: 24),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _l(state, 'System autofill', 'الملء التلقائي للنظام'),
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  style: TextStyle(fontSize: 12.5, color: Colors.grey.shade600),
                ),
              ],
            ),
          ),
          Icon(state.rtl ? Icons.chevron_left : Icons.chevron_right),
        ],
      ),
    );
  }
}

/// Android Autofill Framework status + honest explanation. Netline's own
/// encrypted vault stays separate; this only controls the system service
/// (e.g. Google Password Manager) that Android offers inside pages/apps.
class AutofillScreen extends StatefulWidget {
  const AutofillScreen({super.key, required this.state});
  final BrowserState state;
  @override
  State<AutofillScreen> createState() => _AutofillScreenState();
}

class _AutofillScreenState extends State<AutofillScreen>
    with WidgetsBindingObserver {
  BrowserState get state => widget.state;
  Map<String, dynamic>? _status;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    if (s == AppLifecycleState.resumed) _load();
  }

  Future<void> _load() async {
    try {
      final s = await state.engine.autofillStatus();
      if (mounted) setState(() => _status = s);
    } catch (_) {
      if (mounted) setState(() => _status = const {});
    }
  }

  Future<void> _openSettings() async {
    setState(() => _busy = true);
    try {
      final opened = await state.engine.openAutofillSettings();
      if (!opened) {
        state.toast(
          _l(
            state,
            'Opened general Android settings — search “autofill” there',
            'تم فتح إعدادات أندرويد العامة — ابحث هناك عن «الملء التلقائي»',
          ),
        );
      }
    } catch (_) {
      state.toast(tr(state, 'failed'));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final supported = _status?['supported'] == true;
    final enabled = _status?['enabled'] == true;
    return _V11Scaffold(
      state: state,
      title: _l(state, 'System autofill', 'الملء التلقائي للنظام'),
      actions: [
        IconButton(
          tooltip: tr(state, 'refresh'),
          icon: const Icon(Icons.refresh),
          onPressed: _load,
        ),
      ],
      child: ListView(
        physics: listPhysics,
        padding: const EdgeInsets.all(16),
        children: [
          FeatureCard(
            child: Row(
              children: [
                Icon(
                  _status == null
                      ? Icons.hourglass_empty
                      : enabled
                      ? Icons.check_circle_outline
                      : Icons.info_outline,
                  size: 30,
                  color: enabled ? NLColors.green(context) : null,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    _status == null
                        ? tr(state, 'loading')
                        : !supported
                        ? _l(
                            state,
                            'This device does not support Android autofill.',
                            'هذا الجهاز لا يدعم الملء التلقائي في أندرويد.',
                          )
                        : enabled
                        ? _l(
                            state,
                            'A system autofill service is enabled. Android may offer it in login forms.',
                            'خدمة ملء تلقائي للنظام مفعّلة. قد يعرضها أندرويد في نماذج تسجيل الدخول.',
                          )
                        : _l(
                            state,
                            'No system autofill service is chosen yet.',
                            'لم تُختر خدمة ملء تلقائي للنظام بعد.',
                          ),
                    style: const TextStyle(fontSize: 15, height: 1.5),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          _note(
            _l(
              state,
              'How it works: Android lets one autofill service (for example Google Password Manager or a password-manager app) fill logins across apps and browsers. Choosing it is done in Android settings — Netline cannot pick it for you, and Netline never receives those passwords.',
              'كيف يعمل: يسمح أندرويد لخدمة ملء تلقائي واحدة (مثل مدير كلمات مرور جوجل أو تطبيق مدير كلمات مرور) بملء تسجيلات الدخول عبر التطبيقات والمتصفحات. الاختيار يتم في إعدادات أندرويد — Netline لا يستطيع اختياره عنك، ولا تصله تلك كلمات المرور أبداً.',
            ),
          ),
          _note(
            _l(
              state,
              'Netline’s own encrypted password vault is separate and keeps working either way (Passwords screen, fingerprint/face to open).',
              'خزنة كلمات مرور Netline المشفّرة منفصلة وتظل تعمل في الحالتين (شاشة كلمات المرور، بالبصمة/الوجه لفتحها).',
            ),
          ),
          const SizedBox(height: 8),
          FeatureButton(
            label: _l(
              state,
              'Open Android autofill settings',
              'فتح إعدادات الملء التلقائي في أندرويد',
            ),
            icon: Icons.settings_outlined,
            onPressed: _busy || _status == null || !supported
                ? null
                : _openSettings,
          ),
          if (_status != null && !supported)
            _note(
              _l(
                state,
                'Disabled because this device reports no autofill support.',
                'معطّل لأن هذا الجهاز يفيد بعدم دعم الملء التلقائي.',
              ),
            ),
        ],
      ),
    );
  }
}

// -------------------------------------------------------------- translation --

/// Bottom sheet to translate [tab] on-device (Gecko translation models).
Future<void> showTranslationSheet(
  BuildContext context,
  BrowserState state,
  TabInfo tab,
) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => _TranslationSheet(state: state, tab: tab),
  );
}

class _TranslationSheet extends StatefulWidget {
  const _TranslationSheet({required this.state, required this.tab});
  final BrowserState state;
  final TabInfo tab;
  @override
  State<_TranslationSheet> createState() => _TranslationSheetState();
}

class _TranslationSheetState extends State<_TranslationSheet> {
  BrowserState get state => widget.state;
  bool _loading = true;
  bool _busy = false;
  bool _supported = false;
  String? _detected;
  String? _error;
  List<Map<String, dynamic>> _models = [];
  String _from = 'en';
  String _to = 'ar';
  int? _downloadBytes;

  @override
  void initState() {
    super.initState();
    _to = state.lang == 'ar' ? 'ar' : 'en';
    _from = _to == 'ar' ? 'en' : 'ar';
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final info = await state.engine.translationInfo(widget.tab.id);
      if (!mounted) return;
      final detected = (info['detectedFrom'] ?? widget.tab.translationFrom)
          ?.toString();
      setState(() {
        _supported = info['supported'] == true;
        _detected = (detected == null || detected.isEmpty) ? null : detected;
        _error = info['error']?.toString();
        _models = (info['models'] as List? ?? const [])
            .whereType<Map>()
            .map((m) => m.map((k, v) => MapEntry(k.toString(), v)))
            .toList();
        if (_detected != null) {
          _from = _detected!;
          if (_from == _to) _to = _from == 'ar' ? 'en' : 'ar';
        }
        _loading = false;
      });
      await _refreshSize();
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _supported = false;
        _error = _l(
          state,
          'Translation is not available for this tab.',
          'الترجمة غير متاحة لهذا التبويب.',
        );
      });
    }
  }

  bool _modelDownloaded(String code) => _models.any(
    (m) => m['code']?.toString() == code && m['downloaded'] == true,
  );

  Future<void> _refreshSize() async {
    if (!_supported || _from == _to) {
      if (mounted) setState(() => _downloadBytes = null);
      return;
    }
    try {
      final bytes = await state.engine.translationDownloadSize(_from, _to);
      if (mounted) setState(() => _downloadBytes = bytes);
    } catch (_) {
      if (mounted) setState(() => _downloadBytes = null);
    }
  }

  Future<void> _translate() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final ok = await state.engine.translatePage(
        widget.tab.id,
        from: _from,
        to: _to,
        downloadModel: true,
      );
      if (!mounted) return;
      if (ok) {
        state.toast(_l(state, 'Page translated', 'تمت ترجمة الصفحة'));
        Navigator.of(context).pop();
      } else {
        setState(
          () => _error = _l(
            state,
            'Translation did not start. Check connection and retry.',
            'لم تبدأ الترجمة. تحقق من الاتصال وحاول مجدداً.',
          ),
        );
      }
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = _l(
            state,
            'Translation failed — the language model may need a connection to download first.',
            'فشلت الترجمة — قد يحتاج نموذج اللغة إلى اتصال للتنزيل أولاً.',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _restore() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final ok = await state.engine.restoreTranslation(widget.tab.id);
      if (!mounted) return;
      if (ok) {
        state.toast(
          _l(state, 'Original page restored', 'تمت استعادة الصفحة الأصلية'),
        );
        Navigator.of(context).pop();
      } else {
        setState(
          () => _error = _l(
            state,
            'Nothing to restore — this page is not translated.',
            'لا شيء لاستعادته — هذه الصفحة غير مترجمة.',
          ),
        );
      }
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = _l(
            state,
            'Nothing to restore — this page is not translated.',
            'لا شيء لاستعادته — هذه الصفحة غير مترجمة.',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _langLabel(String code) => switch (code) {
    'ar' => _l(state, 'Arabic', 'العربية'),
    'en' => _l(state, 'English', 'الإنجليزية'),
    _ => code,
  };

  @override
  Widget build(BuildContext context) {
    final sameLang = _from == _to;
    final readyOffline = _modelDownloaded(_from) && _modelDownloaded(_to);
    return Directionality(
      textDirection: state.rtl ? TextDirection.rtl : TextDirection.ltr,
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const Icon(Icons.translate_outlined),
                  const SizedBox(width: 10),
                  Text(
                    _l(state, 'Translate page', 'ترجمة الصفحة'),
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              if (_loading)
                const Padding(
                  padding: EdgeInsets.all(24),
                  child: Center(child: CircularProgressIndicator()),
                )
              else if (!_supported) ...[
                _note(
                  _error ??
                      _l(
                        state,
                        'On-device translation is not supported on this device/build.',
                        'الترجمة على الجهاز غير مدعومة على هذا الجهاز/الإصدار.',
                      ),
                ),
                FeatureButton(
                  label: tr(state, 'close'),
                  filled: false,
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ] else ...[
                _note(
                  _detected != null
                      ? _l(
                          state,
                          'Detected page language: ${_langLabel(_detected!)}',
                          'لغة الصفحة المكتشفة: ${_langLabel(_detected!)}',
                        )
                      : _l(
                          state,
                          'Page language not detected yet — pick it below.',
                          'لم تُكتشف لغة الصفحة بعد — اخترها بالأسفل.',
                        ),
                ),
                Text(
                  _l(state, 'From', 'من'),
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 6),
                _Segmented<String>(
                  options: [
                    ('en', _langLabel('en')),
                    ('ar', _langLabel('ar')),
                    if (_detected != null &&
                        _detected != 'en' &&
                        _detected != 'ar')
                      (_detected!, _langLabel(_detected!)),
                  ],
                  value: _from,
                  onChanged: (v) {
                    setState(() => _from = v);
                    _refreshSize();
                  },
                ),
                const SizedBox(height: 12),
                Text(
                  _l(state, 'To', 'إلى'),
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 6),
                _Segmented<String>(
                  options: [('ar', _langLabel('ar')), ('en', _langLabel('en'))],
                  value: _to,
                  onChanged: (v) {
                    setState(() => _to = v);
                    _refreshSize();
                  },
                ),
                const SizedBox(height: 10),
                _note(
                  sameLang
                      ? _l(
                          state,
                          'Source and target are the same language.',
                          'لغة المصدر والهدف واحدة.',
                        )
                      : readyOffline || _downloadBytes == 0
                      ? _l(
                          state,
                          'Language model already on the device — translation works offline.',
                          'نموذج اللغة موجود على الجهاز — الترجمة تعمل دون اتصال.',
                        )
                      : _downloadBytes != null
                      ? _l(
                          state,
                          'First time needs a one-time model download of about ${_fmtBytes(_downloadBytes!)}; after that it works offline. Translation itself happens on your device.',
                          'أول مرة تحتاج تنزيل نموذج لمرة واحدة بحوالي ${_fmtBytes(_downloadBytes!)}؛ وبعدها تعمل دون اتصال. الترجمة نفسها تتم على جهازك.',
                        )
                      : _l(
                          state,
                          'First time may download a language model once; after that translation works offline, on your device.',
                          'أول مرة قد يُنزَّل نموذج لغة لمرة واحدة؛ وبعدها تعمل الترجمة دون اتصال، على جهازك.',
                        ),
                ),
                if (_error != null)
                  Text(
                    _error!,
                    style: TextStyle(color: NLColors.red(context), height: 1.4),
                  ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: FeatureButton(
                        label: _l(state, 'Translate', 'ترجم'),
                        icon: Icons.translate_outlined,
                        onPressed: _busy || sameLang ? null : _translate,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: FeatureButton(
                        label: _l(state, 'Show original', 'عرض الأصل'),
                        icon: Icons.undo_outlined,
                        filled: false,
                        onPressed: _busy ? null : _restore,
                      ),
                    ),
                  ],
                ),
                if (_busy) ...[
                  const SizedBox(height: 14),
                  const Center(child: CircularProgressIndicator()),
                ],
              ],
            ],
          ),
        ),
      ),
    );
  }
}

// ----------------------------------------------------------- media download --

/// Bottom sheet listing media detected on [tab]: direct files can be
/// downloaded; HLS/DASH streams are labelled and offered PiP/background
/// playback instead. No DRM bypass — protected streams simply have no
/// direct file to download.
Future<void> showMediaDownloadSheet(
  BuildContext context,
  BrowserState state,
  TabInfo tab,
) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => _MediaDownloadSheet(state: state, tab: tab),
  );
}

class _MediaDownloadSheet extends StatefulWidget {
  const _MediaDownloadSheet({required this.state, required this.tab});
  final BrowserState state;
  final TabInfo tab;
  @override
  State<_MediaDownloadSheet> createState() => _MediaDownloadSheetState();
}

class _MediaDownloadSheetState extends State<_MediaDownloadSheet> {
  BrowserState get state => widget.state;
  List<Map<String, dynamic>> _items = [];
  final Set<String> _started = {};
  bool _scanning = false;
  bool _pipBusy = false;

  @override
  void initState() {
    super.initState();
    _items = List.of(widget.tab.mediaItems);
    _scan();
  }

  void _merge(Iterable<Map<String, dynamic>> found) {
    final seen = _items
        .map((m) => (m['url'] ?? m['src'] ?? '').toString())
        .toSet();
    var changed = false;
    for (final m in found) {
      final url = (m['url'] ?? m['src'] ?? '').toString();
      if (url.isEmpty || !seen.add(url)) continue;
      _items.add(m);
      changed = true;
    }
    if (changed && mounted) setState(() {});
  }

  Future<void> _scan() async {
    setState(() => _scanning = true);
    try {
      final result = await engineShield(state, 'scanMedia', const {});
      if (result is Map && result['items'] is List) {
        _merge(
          (result['items'] as List).whereType<Map>().map(
            (m) => m.map((k, v) => MapEntry(k.toString(), v)),
          ),
        );
      }
    } catch (_) {
      /* fall through to the page scan below */
    }
    try {
      final raw = await engineEval(state, '''
JSON.stringify(Array.from(document.querySelectorAll('video,audio')).map(function(el){
  var src = el.currentSrc || el.src || (el.querySelector('source')||{}).src || '';
  return {url: src, kind: el.tagName.toLowerCase(), title: document.title};
}).filter(function(x){ return x.url && x.url.indexOf('blob:') !== 0; }))
''');
      if (raw != null && raw.isNotEmpty) {
        var s = raw;
        if (s.startsWith('"')) s = jsonDecode(s) as String;
        final decoded = jsonDecode(s);
        if (decoded is List) {
          _merge(
            decoded.whereType<Map>().map(
              (m) => m.map((k, v) => MapEntry(k.toString(), v)),
            ),
          );
        }
      }
    } catch (_) {
      /* detection is best-effort */
    }
    if (mounted) setState(() => _scanning = false);
  }

  Future<void> _download(Map<String, dynamic> item, MediaCandidate? c) async {
    final url = (item['url'] ?? item['src'] ?? '').toString();
    if (url.isEmpty || _started.contains(url)) return;
    var filename = '';
    final segments = Uri.tryParse(url)?.pathSegments ?? const <String>[];
    if (segments.isNotEmpty) filename = Uri.decodeComponent(segments.last);
    if (filename.isEmpty || !filename.contains('.')) {
      final ext =
          c?.extension ??
          ((item['kind']?.toString() ?? '').contains('audio') ? 'mp3' : 'mp4');
      filename = 'netline-media-${DateTime.now().millisecondsSinceEpoch}.$ext';
    }
    final id = 'media-${DateTime.now().millisecondsSinceEpoch}';
    setState(() => _started.add(url));
    try {
      await state.engine.startDownload(
        id: id,
        url: url,
        filename: filename,
        referer: widget.tab.url,
      );
      state.toast(
        _l(
          state,
          'Download started — see Downloads',
          'بدأ التنزيل — راجع التنزيلات',
        ),
      );
    } catch (_) {
      if (mounted) setState(() => _started.remove(url));
      state.toast(tr(state, 'failed'));
    }
  }

  Future<void> _pip() async {
    setState(() => _pipBusy = true);
    try {
      final ok = await state.engine.requestPip(widget.tab.id);
      state.toast(
        ok
            ? _l(state, 'Picture-in-picture on', 'تم تشغيل صورة داخل صورة')
            : _l(
                state,
                'Start the video first, then try PiP',
                'شغّل الفيديو أولاً ثم جرّب صورة داخل صورة',
              ),
      );
    } catch (_) {
      state.toast(tr(state, 'failed'));
    } finally {
      if (mounted) setState(() => _pipBusy = false);
    }
  }

  Future<void> _backgroundPlay(
    Map<String, dynamic> item,
    MediaCandidate? c,
  ) async {
    final url = (item['url'] ?? item['src'] ?? '').toString();
    final isVideo =
        c?.kind == MediaKind.video ||
        (item['kind']?.toString() ?? '').contains('video');
    try {
      await state.engine.playMedia(
        url,
        title: (item['title']?.toString().isNotEmpty ?? false)
            ? item['title'].toString()
            : widget.tab.title,
        isVideo: isVideo,
      );
      state.toast(_l(state, 'Playing in background', 'يُشغَّل في الخلفية'));
    } catch (_) {
      state.toast(
        _l(
          state,
          'Background playback failed for this media',
          'فشل التشغيل في الخلفية لهذه الوسائط',
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: state.rtl ? TextDirection.rtl : TextDirection.ltr,
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.of(context).size.height * 0.78,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    const Icon(Icons.movie_outlined),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        _l(state, 'Media on this page', 'وسائط هذه الصفحة'),
                        style: const TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: _l(state, 'Rescan', 'إعادة الفحص'),
                      icon: const Icon(Icons.refresh),
                      onPressed: _scanning ? null : _scan,
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                if (_scanning)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 10),
                    child: Center(child: CircularProgressIndicator()),
                  ),
                Flexible(
                  child: _items.isEmpty && !_scanning
                      ? _emptyState(
                          Icons.movie_outlined,
                          _l(
                            state,
                            'No downloadable media detected on this page. Play the video/audio first, then rescan.',
                            'لم يتم اكتشاف وسائط قابلة للتنزيل في هذه الصفحة. شغّل الفيديو/الصوت أولاً ثم أعد الفحص.',
                          ),
                        )
                      : ListView(
                          physics: listPhysics,
                          shrinkWrap: true,
                          children: [
                            for (final item in _items) ...[
                              _mediaCard(item),
                              const SizedBox(height: 10),
                            ],
                          ],
                        ),
                ),
                const SizedBox(height: 6),
                Row(
                  children: [
                    Expanded(
                      child: FeatureButton(
                        label: _l(
                          state,
                          'Picture-in-picture',
                          'صورة داخل صورة',
                        ),
                        icon: Icons.picture_in_picture_alt_outlined,
                        filled: false,
                        onPressed: _pipBusy ? null : _pip,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: FeatureButton(
                        label: _l(state, 'Playlist PiP', 'PiP قائمة التشغيل'),
                        icon: Icons.queue_music_outlined,
                        filled: false,
                        onPressed: _pipBusy
                            ? null
                            : () async {
                                final ok = await state.engine.playlistPip();
                                state.toast(
                                  ok
                                      ? _l(
                                          state,
                                          'Playlist PiP on',
                                          'تم تشغيل PiP قائمة التشغيل',
                                        )
                                      : _l(
                                          state,
                                          'Nothing playing in the playlist yet',
                                          'لا شيء يُشغَّل في قائمة التشغيل بعد',
                                        ),
                                );
                              },
                      ),
                    ),
                  ],
                ),
                _note(
                  _l(
                    state,
                    'Streams (HLS/DASH) and DRM-protected media have no direct file, so they cannot be downloaded — use PiP/background playback instead. Netline does not bypass DRM.',
                    'البثوث (HLS/DASH) والوسائط المحمية بـ DRM ليس لها ملف مباشر، فلا يمكن تنزيلها — استخدم صورة داخل صورة/التشغيل في الخلفية بدلاً من ذلك. Netline لا يتجاوز DRM.',
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _mediaCard(Map<String, dynamic> item) {
    final url = (item['url'] ?? item['src'] ?? '').toString();
    final candidate = classifyMediaUrl(url);
    final kindText = item['kind']?.toString() ?? '';
    final isStream =
        candidate?.kind == MediaKind.streamManifest ||
        kindText.contains('stream');
    final downloadable =
        !isStream && (candidate?.downloadable ?? item['downloadable'] == true);
    final isAudio =
        candidate?.kind == MediaKind.audio || kindText.contains('audio');
    final title = (item['title']?.toString().isNotEmpty ?? false)
        ? item['title'].toString()
        : url;
    final started = _started.contains(url);
    return FeatureCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(
                isStream
                    ? Icons.stream_outlined
                    : isAudio
                    ? Icons.music_note_outlined
                    : Icons.movie_outlined,
                size: 26,
                color: NLColors.accent(context),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      isStream
                          ? _l(
                              state,
                              'Stream — not directly downloadable',
                              'بث — غير قابل للتنزيل المباشر',
                            )
                          : downloadable
                          ? _l(
                              state,
                              'Direct file${candidate != null ? ' (.${candidate.extension})' : ''}',
                              'ملف مباشر${candidate != null ? ' (.${candidate.extension})' : ''}',
                            )
                          : _l(
                              state,
                              'No direct file detected',
                              'لم يتم اكتشاف ملف مباشر',
                            ),
                      style: TextStyle(
                        fontSize: 12.5,
                        color: Colors.grey.shade600,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: FeatureButton(
                  label: started
                      ? _l(state, 'Downloading…', 'جارٍ التنزيل…')
                      : _l(state, 'Download', 'تنزيل'),
                  icon: started
                      ? Icons.downloading_outlined
                      : Icons.download_outlined,
                  onPressed: downloadable && !started
                      ? () => _download(item, candidate)
                      : null,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: FeatureButton(
                  label: _l(state, 'Background play', 'تشغيل بالخلفية'),
                  icon: Icons.play_circle_outline,
                  filled: false,
                  onPressed: downloadable
                      ? () => _backgroundPlay(item, candidate)
                      : null,
                ),
              ),
            ],
          ),
          if (!downloadable)
            _note(
              _l(
                state,
                'Download/background buttons are off because there is no direct media file here — use Picture-in-picture below.',
                'زرا التنزيل/الخلفية معطّلان لعدم وجود ملف وسائط مباشر هنا — استخدم صورة داخل صورة بالأسفل.',
              ),
            ),
        ],
      ),
    );
  }
}

// --------------------------------------------------------- v1.1 settings -----

/// v1.1 settings block for the Settings screen: data saver + stats, autoplay
/// default, text size/reflow, vertical tabs, gestures, tab sleep and session
/// restore. Every control writes through BrowserState immediately.
class V11SettingsSection extends StatefulWidget {
  const V11SettingsSection({super.key, required this.state});
  final BrowserState state;
  @override
  State<V11SettingsSection> createState() => _V11SettingsSectionState();
}

class _V11SettingsSectionState extends State<V11SettingsSection> {
  BrowserState get state => widget.state;
  double? _textScaleDraft;

  String _dataSaverDescription(String mode) => switch (mode) {
    'lite' => _l(
      state,
      'Large images and autoplaying media wait for your tap.',
      'الصور الكبيرة والوسائط ذات التشغيل التلقائي تنتظر ضغطتك.',
    ),
    'strict' => _l(
      state,
      'Images wait for your tap; media and heavy extras are blocked until you ask.',
      'الصور تنتظر ضغطتك؛ والوسائط والإضافات الثقيلة تُحجب حتى تطلبها.',
    ),
    _ => _l(
      state,
      'Pages load everything normally.',
      'الصفحات تحمّل كل شيء بشكل طبيعي.',
    ),
  };

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: state,
      builder: (context, _) {
        final stats = state.dataSaverStats;
        final blocked = (stats['blockedRequests'] as num?)?.toInt() ?? 0;
        final deferred = (stats['deferred'] as num?)?.toInt() ?? 0;
        final saved = (stats['estimatedSavedBytes'] as num?)?.toInt() ?? 0;
        final byKind = stats['byKind'] is Map
            ? (stats['byKind'] as Map).map((k, v) => MapEntry(k.toString(), v))
            : const <String, dynamic>{};
        final textScale = _textScaleDraft ?? state.textScale;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (state.crashRecovered) ...[
              FeatureCard(
                child: Row(
                  children: [
                    const Icon(Icons.restart_alt_outlined, size: 26),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        _l(
                          state,
                          'Netline recovered your previous session after it closed unexpectedly.',
                          'استعاد Netline جلستك السابقة بعد إغلاقه بشكل غير متوقع.',
                        ),
                        style: const TextStyle(height: 1.45),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
            ],
            _sectionTitle(_l(state, 'Data saver', 'موفّر البيانات')),
            FeatureCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _Segmented<String>(
                    options: [
                      ('off', _l(state, 'Off', 'إيقاف')),
                      ('lite', _l(state, 'Lite', 'خفيف')),
                      ('strict', _l(state, 'Strict', 'صارم')),
                    ],
                    value: state.dataSaverMode,
                    onChanged: (v) => state.setDataSaverMode(v),
                  ),
                  _note(_dataSaverDescription(state.dataSaverMode)),
                  const Divider(height: 20),
                  Row(
                    children: [
                      Expanded(
                        child: _stat(_l(state, 'Blocked', 'محجوب'), '$blocked'),
                      ),
                      Expanded(
                        child: _stat(
                          _l(state, 'Deferred', 'مؤجّل'),
                          '$deferred',
                        ),
                      ),
                      Expanded(
                        child: _stat(
                          _l(state, 'Est. saved', 'توفير تقديري'),
                          _fmtBytes(saved),
                        ),
                      ),
                    ],
                  ),
                  if (byKind.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: [
                        for (final e in byKind.entries)
                          Chip(
                            label: Text(
                              '${e.key}: ${e.value}',
                              style: const TextStyle(fontSize: 12),
                            ),
                            visualDensity: VisualDensity.compact,
                          ),
                      ],
                    ),
                  ],
                  _note(
                    _l(
                      state,
                      'Savings are estimates from blocked/deferred resources, not a meter reading.',
                      'التوفير تقديرات من الموارد المحجوبة/المؤجلة، وليس قراءة عدّاد.',
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 18),
            _sectionTitle(_l(state, 'Reading', 'القراءة')),
            FeatureCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.format_size_outlined, size: 22),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          _l(state, 'Text size', 'حجم النص'),
                          style: const TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      Text(
                        '${(textScale * 100).round()}%',
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                    ],
                  ),
                  Slider(
                    value: textScale.clamp(0.7, 2.0),
                    min: 0.7,
                    max: 2.0,
                    divisions: 13,
                    label: '${(textScale * 100).round()}%',
                    onChanged: (v) => setState(() => _textScaleDraft = v),
                    onChangeEnd: (v) {
                      setState(() => _textScaleDraft = null);
                      state.setTextScale(v, reload: true);
                    },
                  ),
                  Row(
                    children: [
                      Expanded(
                        child: _note(
                          _l(
                            state,
                            'Applies to web pages; the current page reloads when you let go.',
                            'ينطبق على صفحات الويب؛ وتُعاد تحميل الصفحة الحالية عند الإفلات.',
                          ),
                        ),
                      ),
                      TextButton(
                        onPressed: state.textScale == 1.0
                            ? null
                            : () => state.setTextScale(1.0, reload: true),
                        child: Text(_l(state, 'Reset 100%', 'إعادة 100%')),
                      ),
                    ],
                  ),
                  const Divider(height: 20),
                  _switchRow(
                    icon: Icons.wrap_text_outlined,
                    title: _l(state, 'Text reflow', 'إعادة تدفّق النص'),
                    subtitle: _l(
                      state,
                      'Wrap long lines to fit the screen when zooming.',
                      'لفّ الأسطر الطويلة لتناسب الشاشة عند التكبير.',
                    ),
                    value: state.textReflow,
                    onChanged: (v) => state.setTextReflow(v),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 18),
            _sectionTitle(_l(state, 'Tabs & behaviour', 'التبويبات والسلوك')),
            FeatureCard(
              child: Column(
                children: [
                  _switchRow(
                    icon: Icons.play_circle_outline,
                    title: _l(
                      state,
                      'Autoplay by default',
                      'التشغيل التلقائي افتراضياً',
                    ),
                    subtitle: _l(
                      state,
                      'Allow sites to start media with sound. Per-site rules in Site permissions win over this.',
                      'السماح للمواقع ببدء الوسائط بصوت. قواعد كل موقع في أذونات المواقع تتغلّب على هذا.',
                    ),
                    value: state.autoplayDefault,
                    onChanged: (v) => state.setAutoplayDefault(v),
                  ),
                  const Divider(height: 20),
                  _switchRow(
                    icon: Icons.view_sidebar_outlined,
                    title: _l(state, 'Vertical tabs', 'تبويبات عمودية'),
                    subtitle: _l(
                      state,
                      'Show the tab strip as a side rail instead of a row.',
                      'عرض شريط التبويبات كعمود جانبي بدلاً من صف.',
                    ),
                    value: state.verticalTabs,
                    onChanged: (v) => state.setVerticalTabs(v),
                  ),
                  const Divider(height: 20),
                  _switchRow(
                    icon: Icons.gesture_outlined,
                    title: _l(state, 'Gestures', 'الإيماءات'),
                    subtitle: _l(
                      state,
                      'Swipe gestures for tabs and navigation.',
                      'إيماءات السحب للتبويبات والتنقّل.',
                    ),
                    value: state.gesturesEnabled,
                    onChanged: (v) => state.setGesturesEnabled(v),
                  ),
                  const Divider(height: 20),
                  _switchRow(
                    icon: Icons.history_outlined,
                    title: _l(state, 'Restore session', 'استعادة الجلسة'),
                    subtitle: _l(
                      state,
                      'Reopen your tabs when Netline starts again.',
                      'إعادة فتح تبويباتك عند بدء Netline مجدداً.',
                    ),
                    value: state.sessionRestoreEnabled,
                    onChanged: (v) => state.setSessionRestoreEnabled(v),
                  ),
                  const Divider(height: 20),
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: Text(
                      _l(
                        state,
                        'Sleep inactive tabs after',
                        'إسبات التبويبات غير النشطة بعد',
                      ),
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  _Segmented<int>(
                    options: [
                      (5, _l(state, '5 min', '5 د')),
                      (15, _l(state, '15 min', '15 د')),
                      (30, _l(state, '30 min', '30 د')),
                      (60, _l(state, '1 h', 'ساعة')),
                      (0, _l(state, 'Never', 'أبداً')),
                    ],
                    value: state.tabSleepMinutes,
                    onChanged: (v) => state.setTabSleepMinutes(v),
                  ),
                  _note(
                    _l(
                      state,
                      'Sleeping tabs free memory and wake with their page intact. The active, split and playing tabs never sleep.',
                      'التبويبات النائمة تحرّر الذاكرة وتستيقظ بصفحتها كما هي. التبويب النشط والمقسّم والمشغِّل لا تنام أبداً.',
                    ),
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _stat(String label, String value) {
    return Column(
      children: [
        Text(
          value,
          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 2),
        Text(
          label,
          style: TextStyle(fontSize: 12, color: Colors.grey.shade600),
        ),
      ],
    );
  }
}
