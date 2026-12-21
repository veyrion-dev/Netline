import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'features/addons_screen.dart';
import 'features/ai_screen.dart';
import 'features/containers_screen.dart';
import 'features/downloads_screen.dart';
import 'features/mail_screen.dart';
import 'features/passwords_screen.dart';
import 'features/playlist_screen.dart';
import 'features/stats_card.dart';
import 'features/sync_screen.dart';
import 'features/v11_logic.dart';
import 'features/v11_screens.dart';
import 'features/userscripts_screen.dart';
import 'features/vpn_screen.dart';
import 'search_engines.dart';
import 'state.dart';
import 'theme.dart';

const String kUpdateManifestUrl =
    'https://github.com/veyrion-dev/Netline/releases/latest/download/update.json';
const String kAppVersion = '1.1.2';

/// Badge colour per search engine (home bar + engine picker).
Color _engineColor(String id) => switch (id) {
      'duckduckgo' => NLColors.redLight,
      'google' => const Color(0xFF4285F4),
      'bing' => const Color(0xFF008373),
      'startpage' => NLColors.indigo,
      _ => NLColors.orange, // Brave
    };

String _v11(BrowserState state, String en, String ar) =>
    state.lang == 'ar' ? ar : en;

Future<void> _scanQrAndOpen(BuildContext context, BrowserState state) async {
  try {
    final text = await state.engine.scanQr();
    if (text == null || text.trim().isEmpty) return;
    final payload = classifyQrPayload(text);
    switch (payload.kind) {
      case QrPayloadKind.url:
        state.openTab(payload.value);
        if (context.mounted) pushBrowser(context, state);
      case QrPayloadKind.vpnConfig:
        await Clipboard.setData(ClipboardData(text: payload.value));
        state.toast(
          _v11(
            state,
            'VPN config copied — open VPN and paste/scan it there',
            'تم نسخ إعداد VPN — افتح VPN والصقه/امسحه هناك',
          ),
        );
        if (context.mounted) _push(context, VpnScreen(state: state));
      case QrPayloadKind.tabPayload:
        await Clipboard.setData(ClipboardData(text: payload.value));
        state.toast(
          _v11(
            state,
            'Encrypted tab copied — paste it in Receive',
            'تم نسخ التبويب المشفّر — الصقه في الاستقبال',
          ),
        );
        if (context.mounted) {
          _push(context, SendReceiveTabScreen(state: state));
        }
      case QrPayloadKind.text:
        await Clipboard.setData(ClipboardData(text: payload.value));
        state.toast(_v11(state, 'QR text copied', 'تم نسخ نص QR'));
    }
  } catch (e) {
    state.toast('${state.t('failed')}: $e');
  }
}

Future<void> _voiceSearch(BuildContext context, BrowserState state) async {
  try {
    final text = await state.engine.voiceSearch(
      languageTag: state.lang == 'ar' ? 'ar-EG' : 'en-US',
      prompt: state.t('voiceSearch'),
    );
    if (text == null || text.trim().isEmpty) {
      state.toast(state.t('voiceUnavailable'));
      return;
    }
    state.openTab(state.normalizeInput(text.trim()));
    if (context.mounted) pushBrowser(context, state);
  } catch (_) {
    state.toast(state.t('voiceUnavailable'));
  }
}

void pushBrowser(BuildContext context, BrowserState state) {
  Navigator.of(context)
      .push(SpringPage(builder: (_) => BrowserScreen(state: state)));
}

void _push(BuildContext context, Widget screen) {
  Navigator.of(context).push(SpringPage(builder: (_) => screen));
}

/// Root shell: Brave-natural layout with Netline identity — home page with a
/// simple bottom bar (menu ⋮, tab count, search, bookmarks, home).
class NetlineShell extends StatefulWidget {
  const NetlineShell({super.key, required this.state});
  final BrowserState state;

  @override
  State<NetlineShell> createState() => _NetlineShellState();
}

class _NetlineShellState extends State<NetlineShell> {
  BrowserState get state => widget.state;

  @override
  void initState() {
    super.initState();
    state.onOpenBrowser = () {
      if (mounted) pushBrowser(context, state);
    };
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Stack(
        children: [
          Positioned.fill(child: HomeScreen(state: state)),
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: ListenableBuilder(
              listenable: state,
              builder: (context, _) => _SimpleBottomBar(
                state: state,
                onMenu: () => _mainMenu(context),
                onTabs: () => _push(context, TabsScreen(state: state)),
                onSearch: () {
                  state.openTab('');
                  pushBrowser(context, state);
                },
                onBookmarks: () => _push(context, LibraryScreen(state: state)),
                onHome: () => Navigator.of(context).popUntil((r) => r.isFirst),
              ),
            ),
          ),
        ],
      ),
    );
  }

  void _mainMenu(BuildContext context) {
    showGlassSheet<void>(
      context,
      (sheet) => SingleChildScrollView(
        physics: nlPhysics,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SettingRow(
              title: state.t('newTab'),
              icon: CupertinoIcons.add,
              iconColor: NLColors.accent(sheet),
              onTap: () {
                Navigator.of(sheet).pop();
                state.openTab('');
                pushBrowser(context, state);
              },
            ),
            SettingRow(
              title: state.t('newPrivateTab'),
              icon: CupertinoIcons.eye_slash_fill,
              iconColor: NLColors.purple,
              onTap: () {
                Navigator.of(sheet).pop();
                state.openTab('', private: true);
                pushBrowser(context, state);
              },
            ),
            SettingRow(
              title: state.t('bookmarks'),
              icon: CupertinoIcons.bookmark_fill,
              iconColor: NLColors.orange,
              onTap: () {
                Navigator.of(sheet).pop();
                _push(context, LibraryScreen(state: state));
              },
            ),
            SettingRow(
              title: state.t('history'),
              icon: CupertinoIcons.clock_fill,
              iconColor: NLColors.teal,
              onTap: () {
                Navigator.of(sheet).pop();
                _push(context, LibraryScreen(state: state, initialSegment: 1));
              },
            ),
            SettingRow(
              title: state.t('downloads'),
              icon: CupertinoIcons.arrow_down_circle_fill,
              iconColor: NLColors.green(sheet),
              onTap: () {
                Navigator.of(sheet).pop();
                _push(context, DownloadsScreen(state: state));
              },
            ),
            SettingRow(
              title: state.t('scanQr'),
              icon: CupertinoIcons.qrcode_viewfinder,
              iconColor: NLColors.teal,
              onTap: () {
                Navigator.of(sheet).pop();
                unawaited(_scanQrAndOpen(context, state));
              },
            ),
            SettingRow(
              title: state.t('voiceSearch'),
              icon: CupertinoIcons.mic_fill,
              iconColor: NLColors.pink,
              onTap: () {
                Navigator.of(sheet).pop();
                unawaited(_voiceSearch(context, state));
              },
            ),
            SettingRow(
              title: state.t('offlinePages'),
              icon: CupertinoIcons.arrow_down_doc_fill,
              iconColor: NLColors.orange,
              onTap: () {
                Navigator.of(sheet).pop();
                _push(context, OfflinePagesScreen(state: state));
              },
            ),
            SettingRow(
              title: state.t('more'),
              icon: CupertinoIcons.ellipsis_circle_fill,
              iconColor: NLColors.indigo,
              onTap: () {
                Navigator.of(sheet).pop();
                _push(context, MoreScreen(state: state));
              },
            ),
            SettingRow(
              title: state.t('settings'),
              icon: CupertinoIcons.gear_solid,
              iconColor: NLColors.secondaryLabel(sheet),
              onTap: () {
                Navigator.of(sheet).pop();
                _push(context, SettingsScreen(state: state));
              },
            ),
          ],
        ),
      ),
    );
  }
}

/// Simple Brave-style bottom bar: menu ⋮ · tab count · search · bookmarks · home.
class _SimpleBottomBar extends StatelessWidget {
  const _SimpleBottomBar({
    required this.state,
    required this.onMenu,
    required this.onTabs,
    required this.onSearch,
    required this.onBookmarks,
    required this.onHome,
  });

  final BrowserState state;
  final VoidCallback onMenu;
  final VoidCallback onTabs;
  final VoidCallback onSearch;
  final VoidCallback onBookmarks;
  final VoidCallback onHome;

  @override
  Widget build(BuildContext context) {
    Widget btn(IconData icon, VoidCallback onTap) => Expanded(
      child: Pressable(
        onTap: onTap,
        child: SizedBox(
          height: 52,
          child: Icon(icon, size: 25, color: NLColors.label(context)),
        ),
      ),
    );
    return GlassSurface(
      radius: 0,
      tintAlpha: GlassBlurScope.of(context) ? 0.72 : 0.97,
      padding: EdgeInsets.only(
        left: 8,
        right: 8,
        top: 4,
        bottom: MediaQuery.paddingOf(context).bottom + 4,
      ),
      child: Row(
        children: [
          btn(CupertinoIcons.ellipsis_vertical, onMenu),
          Expanded(
            child: Pressable(
              onTap: onTabs,
              child: SizedBox(
                height: 52,
                child: Center(
                  child: Container(
                    width: 30,
                    height: 30,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      border: Border.all(
                        color: NLColors.label(context),
                        width: 1.9,
                      ),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      '${state.tabs.length}',
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
          btn(CupertinoIcons.search, onSearch),
          btn(CupertinoIcons.bookmark, onBookmarks),
          btn(CupertinoIcons.house, onHome),
        ],
      ),
    );
  }
}

class _Page extends StatelessWidget {
  const _Page({required this.title, required this.child, this.trailing});
  final String title;
  final Widget child;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return GlowBackground(
      child: SafeArea(
        bottom: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 14, 20, 6),
              child: Row(
                children: [
                  if (Navigator.of(context).canPop())
                    Pressable(
                      onTap: () => Navigator.of(context).pop(),
                      child: Padding(
                        padding: const EdgeInsetsDirectional.only(end: 8),
                        child: Icon(
                          Directionality.of(context) == TextDirection.rtl
                              ? CupertinoIcons.chevron_forward
                              : CupertinoIcons.chevron_back,
                          size: 28,
                          color: NLColors.accent(context),
                        ),
                      ),
                    ),
                  Expanded(
                    child: Text(
                      title,
                      style: TextStyle(
                        fontSize: 32,
                        fontWeight: FontWeight.w800,
                        color: NLColors.label(context),
                      ),
                    ),
                  ),
                  ?trailing,
                ],
              ),
            ),
            Expanded(child: child),
          ],
        ),
      ),
    );
  }
}

class _SearchField extends StatelessWidget {
  const _SearchField({
    required this.hint,
    required this.onSubmitted,
    this.controller,
    this.onChanged,
    this.autofocus = false,
  });
  final String hint;
  final ValueChanged<String> onSubmitted;
  final TextEditingController? controller;
  final ValueChanged<String>? onChanged;
  final bool autofocus;

  @override
  Widget build(BuildContext context) {
    return GlassSurface(
      radius: 16,
      padding: const EdgeInsets.symmetric(horizontal: 14),
      child: TextField(
        controller: controller,
        autofocus: autofocus,
        onSubmitted: onSubmitted,
        onChanged: onChanged,
        textInputAction: TextInputAction.go,
        keyboardType: TextInputType.url,
        autocorrect: false,
        decoration: InputDecoration(
          border: InputBorder.none,
          icon: Icon(
            CupertinoIcons.search,
            size: 20,
            color: NLColors.secondaryLabel(context),
          ),
          hintText: hint,
          hintStyle: TextStyle(color: NLColors.secondaryLabel(context)),
        ),
        style: const TextStyle(fontSize: 17),
      ),
    );
  }
}

Widget _favicon(
  BuildContext context,
  String url,
  String title, {
  double size = 44,
  Color? tint,
}) {
  final host = Uri.tryParse(url)?.host ?? '';
  final letter =
      (title.isNotEmpty ? title : host).characters.firstOrNull?.toUpperCase() ??
      '?';
  final color =
      tint ?? NLColors.palette[host.hashCode.abs() % NLColors.palette.length];
  return Container(
    width: size,
    height: size,
    alignment: Alignment.center,
    decoration: BoxDecoration(
      color: color.withValues(alpha: 0.18),
      borderRadius: BorderRadius.circular(size * 0.3),
    ),
    child: Text(
      letter,
      style: TextStyle(
        fontSize: size * 0.42,
        fontWeight: FontWeight.w700,
        color: color,
      ),
    ),
  );
}

// --------------------------------------------------------------------- Home
/// Brave-natural home with Netline identity: full wallpaper, wide top
/// search/address bar (Netline shield + search-engine badge), translucent
/// privacy-stats card, pinned sites, shortcuts. Light glass only.
class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key, required this.state});
  final BrowserState state;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: state,
      builder: (context, _) => Stack(
        fit: StackFit.expand,
        children: [
          _wallpaper(context),
          SafeArea(
            bottom: false,
            child: ListView(
              physics: nlPhysics,
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 110),
              children: [
                StaggerIn(index: 0, child: _topSearchBar(context)),
                const SizedBox(height: 16),
                StaggerIn(index: 1, child: StatsCard(state: state)),
                _homeSectionTitle(
                  context,
                  state.t('pinned'),
                  trailing: Pressable(
                    onTap: () => _addPinnedDialog(context),
                    child: const Icon(
                      CupertinoIcons.add_circled_solid,
                      color: Colors.white,
                      size: 26,
                    ),
                  ),
                ),
                StaggerIn(index: 2, child: _pinnedGrid(context)),
                _homeSectionTitle(context, state.t('shortcuts')),
                StaggerIn(index: 3, child: _shortcuts(context)),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _homeSectionTitle(
    BuildContext context,
    String text, {
    Widget? trailing,
  }) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 22, 4, 10),
      child: Row(
        children: [
          Expanded(
            child: Text(
              text,
              style: const TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.w700,
                color: Colors.white,
                shadows: [Shadow(color: Colors.black54, blurRadius: 8)],
              ),
            ),
          ),
          ?trailing,
        ],
      ),
    );
  }

  /// Full-screen wallpaper: user's image, or the original Netline gradient
  /// artwork (painted, no third-party assets).
  Widget _wallpaper(BuildContext context) {
    final path = state.homeWallpaperPath;
    if (path != null && path.isNotEmpty) {
      return Stack(
        fit: StackFit.expand,
        children: [
          Image.file(
            File(path),
            fit: BoxFit.cover,
            errorBuilder: (_, _, _) =>
                _NetlineWallpaper(index: state.effectiveWallpaperIndex),
          ),
          const DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Color(0x33000000), Color(0x66000000)],
              ),
            ),
          ),
        ],
      );
    }
    return _NetlineWallpaper(index: state.effectiveWallpaperIndex);
  }

  /// Wide top search/address bar: Netline shield, engine badge, hint text.
  Widget _topSearchBar(BuildContext context) {
    final engine = searchEngineById(state.searchEngine);
    return GlassSurface(
      radius: 26,
      tintAlpha: GlassBlurScope.of(context) ? 0.78 : 0.97,
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
      child: Row(
        children: [
          // Netline shield — opens the privacy stats / shield summary.
          Pressable(
            onTap: () => _shieldSummary(context),
            child: const SizedBox(
              width: 44,
              height: 44,
              child: Icon(
                CupertinoIcons.shield_fill,
                size: 25,
                color: NLColors.orange,
              ),
            ),
          ),
          Expanded(
            child: TextField(
              onSubmitted: (v) {
                if (v.trim().isEmpty) return;
                state.openInput(v);
                pushBrowser(context, state);
              },
              textInputAction: TextInputAction.go,
              keyboardType: TextInputType.url,
              autocorrect: false,
              decoration: InputDecoration(
                border: InputBorder.none,
                hintText: state.t('searchOrTypeUrl'),
                hintStyle: TextStyle(color: NLColors.secondaryLabel(context)),
              ),
              style: const TextStyle(fontSize: 17),
            ),
          ),
          // Search-engine badge — tap to switch search engine.
          Pressable(
            onTap: () => _engineSheet(context),
            child: Container(
              width: 34,
              height: 34,
              margin: const EdgeInsetsDirectional.only(end: 6),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: _engineColor(engine.id),
                shape: BoxShape.circle,
              ),
              child: Text(
                engine.badge,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 17,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  void _shieldSummary(BuildContext context) {
    showGlassSheet<void>(
      context,
      (sheet) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Icon(
                CupertinoIcons.shield_fill,
                color: NLColors.orange,
                size: 30,
              ),
              const SizedBox(width: 10),
              Text(
                state.t('shield'),
                style: const TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            '${state.blockedTotal} ${state.t('blockedTotal')}',
            style: const TextStyle(fontSize: 17),
          ),
          const SizedBox(height: 14),
          _primaryButton(sheet, state.t('privacy'), () {
            Navigator.of(sheet).pop();
            _push(context, SettingsScreen(state: state));
          }),
        ],
      ),
    );
  }

  void _engineSheet(BuildContext context) {
    showGlassSheet<void>(
      context,
      (sheet) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            state.t('searchEngine'),
            style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 12),
          for (final engine in kSearchEngines)
            SettingRow(
              title: engine.label,
              icon: CupertinoIcons.search,
              iconColor: _engineColor(engine.id),
              trailing: state.searchEngine == engine.id
                  ? Icon(
                      CupertinoIcons.checkmark,
                      color: NLColors.accent(sheet),
                    )
                  : null,
              onTap: () {
                unawaited(state.setSearchEngine(engine.id));
                Navigator.of(sheet).pop();
              },
            ),
        ],
      ),
    );
  }

  Widget _pinnedGrid(BuildContext context) {
    return GridView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 5,
        mainAxisSpacing: 10,
        crossAxisSpacing: 10,
        childAspectRatio: 0.95,
      ),
      itemCount: state.pinned.length,
      itemBuilder: (context, i) {
        final p = state.pinned[i];
        return Pressable(
          onTap: () {
            state.openTab(p.url);
            pushBrowser(context, state);
          },
          onLongPress: () => showGlassSheet<void>(
            context,
            (sheet) => Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  p.title,
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                Text(
                  p.url,
                  style: TextStyle(color: NLColors.secondaryLabel(sheet)),
                ),
                const SizedBox(height: 12),
                SettingRow(
                  title: state.t('open'),
                  icon: CupertinoIcons.globe,
                  onTap: () {
                    Navigator.of(sheet).pop();
                    state.openTab(p.url);
                    pushBrowser(context, state);
                  },
                ),
                SettingRow(
                  title: state.t('removePinned'),
                  icon: CupertinoIcons.pin_slash_fill,
                  iconColor: NLColors.red(sheet),
                  destructive: true,
                  onTap: () {
                    Navigator.of(sheet).pop();
                    state.removePinned(p);
                  },
                ),
              ],
            ),
          ),
          child: GlassCard(
            padding: const EdgeInsets.all(6),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                _favicon(context, p.url, p.title),
                const SizedBox(height: 6),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    p.title,
                    maxLines: 1,
                    softWrap: false,
                    style: const TextStyle(fontSize: 12),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _shortcuts(BuildContext context) {
    final items =
        <({IconData icon, String label, Color color, VoidCallback go})>[
          (
            icon: CupertinoIcons.eye_slash_fill,
            label: state.t('privateTab'),
            color: NLColors.purple,
            go: () {
              state.openTab('', private: true);
              pushBrowser(context, state);
            },
          ),
          (
            icon: CupertinoIcons.envelope_fill,
            label: state.t('mail'),
            color: NLColors.teal,
            go: () => _push(context, MailScreen(state: state)),
          ),
          (
            icon: CupertinoIcons.sparkles,
            label: state.t('ai'),
            color: NLColors.indigo,
            go: () => _push(context, AiScreen(state: state)),
          ),
          (
            icon: CupertinoIcons.arrow_down_circle_fill,
            label: state.t('downloads'),
            color: NLColors.green(context),
            go: () => _push(context, DownloadsScreen(state: state)),
          ),
          (
            icon: CupertinoIcons.lock_fill,
            label: state.t('passwords'),
            color: NLColors.orange,
            go: () => _push(context, PasswordsScreen(state: state)),
          ),
          (
            icon: CupertinoIcons.square_grid_2x2_fill,
            label: state.t('addons'),
            color: NLColors.pink,
            go: () => _push(context, AddonsScreen(state: state)),
          ),
        ];
    return SizedBox(
      height: 80,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        physics: nlPhysics,
        itemCount: items.length,
        separatorBuilder: (_, _) => const SizedBox(width: 12),
        itemBuilder: (context, i) {
          final item = items[i];
          return Pressable(
            onTap: item.go,
            child: GlassCard(
              padding: const EdgeInsets.all(8),
              child: SizedBox(
                width: 58,
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Container(
                      width: 34,
                      height: 34,
                      decoration: BoxDecoration(
                        color: item.color,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Icon(item.icon, color: Colors.white, size: 22),
                    ),
                    const SizedBox(height: 7),
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        item.label,
                        maxLines: 1,
                        softWrap: false,
                        style: const TextStyle(fontSize: 12),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  void _addPinnedDialog(BuildContext context) {
    final titleCtl = TextEditingController();
    final urlCtl = TextEditingController();
    showGlassSheet<void>(
      context,
      (sheet) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            state.t('addPinned'),
            style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 14),
          _sheetField(sheet, state.t('siteTitle'), titleCtl),
          const SizedBox(height: 10),
          _sheetField(sheet, state.t('siteUrl'), urlCtl, url: true),
          const SizedBox(height: 16),
          _primaryButton(sheet, state.t('add'), () {
            if (urlCtl.text.trim().isEmpty) return;
            state.addPinned(titleCtl.text.trim(), urlCtl.text.trim());
            Navigator.of(sheet).pop();
          }),
        ],
      ),
    );
  }
}

/// Original Netline default wallpaper: deep gradient + soft glow orbs +
/// fine network lines, painted in code (no third-party/Brave assets).
/// Six built-in wallpapers painted in code (original artwork, no
/// third-party assets/licences): navy/teal/gold nature-abstract palettes.
const wallpaperPalettes = <List<Color>>[
  [Color(0xFF0B1E4B), Color(0xFF123A7A), Color(0xFF0E5E6E), Color(0xFF0A2A3A)],
  [Color(0xFF062A2E), Color(0xFF0E5E6E), Color(0xFF1FB6C1), Color(0xFF083344)],
  [Color(0xFF1A1033), Color(0xFF3B2A6B), Color(0xFF0E7C86), Color(0xFF0B1E4B)],
  [Color(0xFF2A1A08), Color(0xFF6B4A1A), Color(0xFFD9A441), Color(0xFF123A7A)],
  [Color(0xFF041E2E), Color(0xFF0A3A5E), Color(0xFF18B7A6), Color(0xFF062A2E)],
  [Color(0xFF0A2A3A), Color(0xFF0E7C86), Color(0xFFD9A441), Color(0xFF1A1033)],
];

class _NetlineWallpaper extends StatelessWidget {
  const _NetlineWallpaper({this.index = 0});
  final int index;

  @override
  Widget build(BuildContext context) {
    final colors = wallpaperPalettes[index % wallpaperPalettes.length];
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: colors,
          stops: const [0, 0.45, 0.78, 1],
        ),
      ),
      child: CustomPaint(
        painter: _WallpaperPainter(accent: colors[2]),
        size: Size.infinite,
      ),
    );
  }
}

class _WallpaperPainter extends CustomPainter {
  const _WallpaperPainter({this.accent = const Color(0xFF18B7A6)});
  final Color accent;

  @override
  void paint(Canvas canvas, Size size) {
    void orb(Offset center, double radius, Color color) {
      canvas.drawCircle(
        center,
        radius,
        Paint()
          ..shader = RadialGradient(colors: [color, color.withValues(alpha: 0)])
              .createShader(Rect.fromCircle(center: center, radius: radius)),
      );
    }

    orb(
      Offset(size.width * 0.85, size.height * 0.12),
      size.width * 0.55,
      const Color(0xFF2E7CF6).withValues(alpha: 0.45),
    );
    orb(
      Offset(size.width * 0.1, size.height * 0.55),
      size.width * 0.5,
      accent.withValues(alpha: 0.35),
    );
    orb(
      Offset(size.width * 0.75, size.height * 0.92),
      size.width * 0.45,
      const Color(0xFFFF7A1A).withValues(alpha: 0.22),
    );

    // Fine "net lines" connecting nodes — Netline identity motif.
    final nodes = <Offset>[
      Offset(size.width * 0.15, size.height * 0.2),
      Offset(size.width * 0.45, size.height * 0.12),
      Offset(size.width * 0.8, size.height * 0.28),
      Offset(size.width * 0.3, size.height * 0.42),
      Offset(size.width * 0.65, size.height * 0.55),
      Offset(size.width * 0.2, size.height * 0.72),
      Offset(size.width * 0.55, size.height * 0.85),
      Offset(size.width * 0.88, size.height * 0.75),
    ];
    final line = Paint()
      ..color = Colors.white.withValues(alpha: 0.13)
      ..strokeWidth = 1;
    for (var i = 0; i < nodes.length; i++) {
      for (var j = i + 1; j < nodes.length; j++) {
        if ((nodes[i] - nodes[j]).distance < size.width * 0.48) {
          canvas.drawLine(nodes[i], nodes[j], line);
        }
      }
    }
    final dot = Paint()..color = Colors.white.withValues(alpha: 0.5);
    for (final n in nodes) {
      canvas.drawCircle(n, 2.4, dot);
    }
  }

  @override
  bool shouldRepaint(_WallpaperPainter oldDelegate) =>
      oldDelegate.accent != accent;
}

Widget _sheetField(
  BuildContext context,
  String hint,
  TextEditingController ctl, {
  bool url = false,
  bool autofocus = false,
}) {
  return Container(
    decoration: BoxDecoration(
      color: NLColors.fieldFill(context),
      borderRadius: BorderRadius.circular(12),
    ),
    padding: const EdgeInsets.symmetric(horizontal: 14),
    child: TextField(
      controller: ctl,
      autofocus: autofocus,
      keyboardType: url ? TextInputType.url : TextInputType.text,
      autocorrect: false,
      decoration: InputDecoration(
        border: InputBorder.none,
        hintText: hint,
        hintStyle: TextStyle(color: NLColors.secondaryLabel(context)),
      ),
    ),
  );
}

Widget _primaryButton(BuildContext context, String label, VoidCallback onTap) {
  return Pressable(
    onTap: onTap,
    child: Container(
      height: 50,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: NLColors.accent(context),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Text(
        label,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 17,
          fontWeight: FontWeight.w600,
        ),
      ),
    ),
  );
}

// ------------------------------------------------------------------ Browser
class BrowserScreen extends StatefulWidget {
  const BrowserScreen({super.key, required this.state});
  final BrowserState state;

  @override
  State<BrowserScreen> createState() => _BrowserScreenState();
}

class _BrowserScreenState extends State<BrowserScreen> {
  BrowserState get state => widget.state;
  double _splitRatio = 0.5;

  @override
  void initState() {
    super.initState();
    unawaited(state.activateTab(state.activeTabId));
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: state,
      builder: (context, _) {
        final tab = state.active;
        final dark = NLColors.isDark(context) || tab.private;
        return PopScope(
          canPop: false,
          onPopInvokedWithResult: (didPop, _) async {
            if (didPop) return;
            if (tab.canGoBack) {
              tab.navIndex--;
              await state.engine.goBack(tab.id).catchError((_) {});
            } else if (mounted) {
              Navigator.of(context).pop();
            }
          },
          child: Scaffold(
            backgroundColor: tab.private ? const Color(0xFF120A24) : null,
            body: Stack(
              children: [
                Positioned.fill(child: _browserBody(context, tab)),
                if (!state.fullscreen) ...[
                  if (tab.loading)
                    Positioned(
                      top: MediaQuery.paddingOf(context).top,
                      left: 0,
                      right: 0,
                      child: TweenAnimationBuilder<double>(
                        tween: Tween(end: tab.progress / 100),
                        duration: NLSpring.fast,
                        curve: NLSpring.move,
                        builder: (_, v, _) => LinearProgressIndicator(
                          value: v.clamp(0.02, 1),
                          minHeight: 2.5,
                          color: NLColors.accent(context),
                          backgroundColor: Colors.transparent,
                        ),
                      ),
                    ),
                  if (tab.appMode)
                    Positioned(
                      left: 12,
                      right: 12,
                      top: MediaQuery.paddingOf(context).top + 8,
                      child: _appModeBar(context, tab),
                    )
                  else
                    Positioned(
                      left: 12,
                      right: 12,
                      bottom: MediaQuery.paddingOf(context).bottom + 10,
                      child: _addressBar(context, tab, dark),
                    ),
                ],
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _geckoView(TabInfo tab) => tab.isBlank
      ? _blankTab(context, tab)
      : AndroidView(
          key: ValueKey('gecko-${tab.id}'),
          viewType: 'netline/gecko',
          creationParams: {'tabId': tab.id},
          creationParamsCodec: const StandardMessageCodec(),
        );

  Widget _browserBody(BuildContext context, TabInfo tab) {
    final split = state.splitTab;
    Widget body;
    if (split == null || split.id == tab.id) {
      body = _geckoView(tab);
    } else {
      body = LayoutBuilder(
        builder: (context, constraints) {
          final horizontal = constraints.maxWidth >= constraints.maxHeight;
          final divider = GestureDetector(
            behavior: HitTestBehavior.opaque,
            onHorizontalDragUpdate: horizontal
                ? (d) => setState(() {
                    _splitRatio =
                        (_splitRatio + d.delta.dx / constraints.maxWidth).clamp(
                          0.25,
                          0.75,
                        );
                  })
                : null,
            onVerticalDragUpdate: horizontal
                ? null
                : (d) => setState(() {
                    _splitRatio =
                        (_splitRatio + d.delta.dy / constraints.maxHeight)
                            .clamp(0.25, 0.75);
                  }),
            child: Container(
              width: horizontal ? 10 : null,
              height: horizontal ? null : 10,
              color: NLColors.separator(context),
              child: Icon(
                horizontal
                    ? CupertinoIcons.ellipsis_vertical
                    : CupertinoIcons.ellipsis,
                size: 18,
                color: NLColors.secondaryLabel(context),
              ),
            ),
          );
          Widget pane(TabInfo paneTab, bool focused) => Expanded(
            flex: focused
                ? (_splitRatio * 100).round()
                : ((1 - _splitRatio) * 100).round(),
            child: Stack(
              children: [
                Positioned.fill(child: _geckoView(paneTab)),
                Positioned(
                  left: 8,
                  right: 8,
                  top: MediaQuery.paddingOf(context).top + 6,
                  child: Pressable(
                    onTap: () => unawaited(state.activateTab(paneTab.id)),
                    child: GlassSurface(
                      radius: 16,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 7,
                      ),
                      child: Row(
                        children: [
                          _favicon(
                            context,
                            paneTab.url,
                            paneTab.title,
                            size: 22,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              paneTab.title.isEmpty
                                  ? paneTab.url
                                  : paneTab.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontWeight: focused
                                    ? FontWeight.w800
                                    : FontWeight.w600,
                                color: NLColors.label(context),
                              ),
                            ),
                          ),
                          if (focused)
                            Icon(
                              CupertinoIcons.checkmark_circle_fill,
                              size: 18,
                              color: NLColors.accent(context),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          );
          return horizontal
              ? Row(children: [pane(tab, true), divider, pane(split, false)])
              : Column(
                  children: [pane(tab, true), divider, pane(split, false)],
                );
        },
      );
    }
    if (state.verticalTabs) {
      body = Row(
        children: [
          _verticalTabRail(context, tab),
          Expanded(child: body),
        ],
      );
    }
    if (!state.gesturesEnabled) return body;
    return Stack(
      children: [
        Positioned.fill(child: body),
        PositionedDirectional(
          start: 0,
          top: 0,
          bottom: 90,
          width: 18,
          child: GestureDetector(
            behavior: HitTestBehavior.translucent,
            onHorizontalDragEnd: (d) {
              if ((d.primaryVelocity ?? 0) > 250) _switchTab(-1);
            },
          ),
        ),
        PositionedDirectional(
          end: 0,
          top: 0,
          bottom: 90,
          width: 18,
          child: GestureDetector(
            behavior: HitTestBehavior.translucent,
            onHorizontalDragEnd: (d) {
              if ((d.primaryVelocity ?? 0) < -250) _switchTab(1);
            },
          ),
        ),
      ],
    );
  }

  void _switchTab(int delta) {
    if (state.tabs.length < 2) return;
    final index = state.tabs.indexWhere((t) => t.id == state.activeTabId);
    if (index < 0) return;
    final next = state.tabs[(index + delta) % state.tabs.length];
    unawaited(state.activateTab(next.id));
  }

  Widget _verticalTabRail(BuildContext context, TabInfo active) {
    return Container(
      width: 64,
      padding: EdgeInsets.only(
        top: MediaQuery.paddingOf(context).top + 8,
        bottom: 96,
      ),
      color: NLColors.fieldFill(context).withValues(alpha: 0.55),
      child: ListView(
        physics: nlPhysics,
        children: [
          for (final tab in state.tabs)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
              child: Pressable(
                onTap: () => unawaited(state.activateTab(tab.id)),
                onLongPress: () => _tabQuickMenu(context, tab),
                child: Container(
                  padding: const EdgeInsets.all(7),
                  decoration: BoxDecoration(
                    color: tab.id == active.id
                        ? NLColors.accent(context).withValues(alpha: 0.18)
                        : Colors.transparent,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(
                      color: tab.id == active.id
                          ? NLColors.accent(context)
                          : Colors.transparent,
                    ),
                  ),
                  child: Column(
                    children: [
                      _favicon(context, tab.url, tab.title, size: 34),
                      if (tab.sleeping)
                        Icon(
                          CupertinoIcons.moon_zzz_fill,
                          size: 13,
                          color: NLColors.secondaryLabel(context),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          Pressable(
            onTap: () => state.openTab(''),
            child: const Padding(
              padding: EdgeInsets.all(12),
              child: Icon(CupertinoIcons.add_circled, size: 28),
            ),
          ),
        ],
      ),
    );
  }

  void _tabQuickMenu(BuildContext context, TabInfo tab) {
    showGlassSheet<void>(
      context,
      (sheet) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            tab.title.isEmpty ? tab.url : tab.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 12),
          SettingRow(
            title: state.t('splitScreen'),
            icon: CupertinoIcons.rectangle_split_3x1_fill,
            onTap: () {
              Navigator.of(sheet).pop();
              state.setSplitTab(tab.id == state.activeTabId ? null : tab.id);
            },
          ),
          SettingRow(
            title: tab.sleeping ? state.t('wakeTab') : state.t('sleepNow'),
            icon: CupertinoIcons.moon_zzz_fill,
            onTap: () {
              Navigator.of(sheet).pop();
              if (tab.sleeping) {
                unawaited(state.activateTab(tab.id));
              } else {
                unawaited(state.sleepTab(tab.id));
              }
            },
          ),
          SettingRow(
            title: state.t('closeTab'),
            icon: CupertinoIcons.xmark_circle_fill,
            destructive: true,
            onTap: () {
              Navigator.of(sheet).pop();
              state.closeTab(tab.id);
            },
          ),
        ],
      ),
    );
  }

  Widget _appModeBar(BuildContext context, TabInfo tab) {
    return GlassBar(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      child: Row(
        children: [
          _favicon(context, tab.url, tab.title, size: 28),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              tab.title.isEmpty ? tab.host : tab.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
          ),
          _barButton(
            context,
            CupertinoIcons.arrow_clockwise,
            () => unawaited(state.engine.reload(tab.id).catchError((_) {})),
          ),
          _barButton(
            context,
            CupertinoIcons.ellipsis,
            () => _browserMenu(context, tab),
          ),
        ],
      ),
    );
  }

  Widget _blankTab(BuildContext context, TabInfo tab) {
    return GlowBackground(
      private: tab.private,
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 40, 20, 120),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Icon(
                tab.private
                    ? CupertinoIcons.eye_slash_fill
                    : CupertinoIcons.globe,
                size: 54,
                color: tab.private ? NLColors.purple : NLColors.accent(context),
              ),
              const SizedBox(height: 16),
              Text(
                tab.private ? state.t('privateTab') : state.t('newTab'),
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 26,
                  fontWeight: FontWeight.w800,
                  color: tab.private ? Colors.white : NLColors.label(context),
                ),
              ),
              if (tab.private) ...[
                const SizedBox(height: 8),
                Text(
                  state.t('privateNote'),
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Color(0xFFB9A8E8)),
                ),
              ],
              const SizedBox(height: 26),
              _SearchField(
                hint: state.t('searchOrTypeUrl'),
                autofocus: true,
                onSubmitted: (v) {
                  if (v.trim().isNotEmpty) state.navigateActive(v);
                },
              ),
              const SizedBox(height: 14),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Pressable(
                    onTap: () => unawaited(_voiceSearch(context, state)),
                    child: GlassSurface(
                      radius: 22,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 10,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(CupertinoIcons.mic_fill, size: 19),
                          const SizedBox(width: 7),
                          Text(state.t('voiceSearch')),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Pressable(
                    onTap: () => unawaited(_scanQrAndOpen(context, state)),
                    child: GlassSurface(
                      radius: 22,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 10,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(
                            CupertinoIcons.qrcode_viewfinder,
                            size: 19,
                          ),
                          const SizedBox(width: 7),
                          Text(state.t('scanQr')),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 22),
              Wrap(
                spacing: 10,
                runSpacing: 10,
                alignment: WrapAlignment.center,
                children: [
                  for (final p in state.pinned.take(8))
                    Pressable(
                      onTap: () => state.navigateActive(p.url),
                      child: GlassSurface(
                        radius: 22,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 9,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            _favicon(context, p.url, p.title, size: 22),
                            const SizedBox(width: 8),
                            Text(
                              p.title,
                              style: TextStyle(
                                color: tab.private
                                    ? Colors.white
                                    : NLColors.label(context),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _addressBar(BuildContext context, TabInfo tab, bool dark) {
    final host = tab.host;
    final blocked = state.blockedFor(host);
    final rules = state.rulesFor(host);
    return GestureDetector(
      onVerticalDragEnd: state.gesturesEnabled
          ? (d) {
              if ((d.primaryVelocity ?? 0) > 350) {
                unawaited(state.engine.reload(tab.id).catchError((_) {}));
              }
            }
          : null,
      onHorizontalDragEnd: state.gesturesEnabled
          ? (d) {
              final v = d.primaryVelocity ?? 0;
              if (v > 450) _switchTab(-1);
              if (v < -450) _switchTab(1);
            }
          : null,
      child: GlassBar(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
        child: Row(
          children: [
            _barButton(
              context,
              CupertinoIcons.chevron_back,
              tab.canGoBack
                  ? () {
                      tab.navIndex--;
                      unawaited(state.engine.goBack(tab.id).catchError((_) {}));
                    }
                  : null,
            ),
            _barButton(
              context,
              CupertinoIcons.chevron_forward,
              tab.canGoForward
                  ? () {
                      tab.navIndex++;
                      unawaited(
                        state.engine.goForward(tab.id).catchError((_) {}),
                      );
                    }
                  : null,
            ),
            Expanded(
              child: Pressable(
                onTap: () => _editAddress(context, tab),
                child: Container(
                  height: 42,
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  decoration: BoxDecoration(
                    color: NLColors.fieldFill(context).withValues(alpha: 0.75),
                    borderRadius: BorderRadius.circular(21),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        tab.private
                            ? CupertinoIcons.eye_slash_fill
                            : (tab.url.startsWith('https')
                                  ? CupertinoIcons.lock_fill
                                  : CupertinoIcons.globe),
                        size: 15,
                        color: tab.private
                            ? NLColors.purple
                            : NLColors.secondaryLabel(context),
                      ),
                      const SizedBox(width: 7),
                      Expanded(
                        child: Text(
                          tab.isBlank
                              ? state.t('searchOrTypeUrl')
                              : (host.isEmpty ? tab.url : host),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 15,
                            color: tab.isBlank
                                ? NLColors.secondaryLabel(context)
                                : NLColors.label(context),
                          ),
                        ),
                      ),
                      if (tab.container != null)
                        Container(
                          width: 9,
                          height: 9,
                          decoration: BoxDecoration(
                            color: state.containerColor(tab.container),
                            shape: BoxShape.circle,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
            _barButton(
              context,
              tab.loading
                  ? CupertinoIcons.xmark
                  : CupertinoIcons.arrow_clockwise,
              () => unawaited(
                (tab.loading
                        ? state.engine.stop(tab.id)
                        : state.engine.reload(tab.id))
                    .catchError((_) {}),
              ),
            ),
            // Shield with blocked counter badge.
            Pressable(
              onTap: () => _shieldPanel(context, tab),
              child: SizedBox(
                width: 44,
                height: 44,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    Icon(
                      rules['enabled'] == true
                          ? CupertinoIcons.shield_fill
                          : CupertinoIcons.shield_slash_fill,
                      size: 23,
                      color: rules['enabled'] == true
                          ? NLColors.green(context)
                          : NLColors.red(context),
                    ),
                    if (blocked > 0)
                      PositionedDirectional(
                        top: 2,
                        end: 0,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 5,
                            vertical: 1,
                          ),
                          decoration: BoxDecoration(
                            color: NLColors.red(context),
                            borderRadius: BorderRadius.circular(9),
                          ),
                          child: Text(
                            blocked > 999 ? '999+' : '$blocked',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 10,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            // Tabs count.
            Pressable(
              onTap: () =>
                  _push(context, TabsScreen(state: state, inBrowser: true)),
              child: Container(
                width: 30,
                height: 30,
                margin: const EdgeInsets.symmetric(horizontal: 4),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  border: Border.all(
                    color: NLColors.label(context),
                    width: 1.8,
                  ),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  '${state.tabs.length}',
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
            _barButton(
              context,
              CupertinoIcons.ellipsis,
              () => _browserMenu(context, tab),
            ),
          ],
        ),
      ),
    );
  }

  Widget _barButton(BuildContext context, IconData icon, VoidCallback? onTap) {
    return Pressable(
      onTap: onTap,
      child: SizedBox(
        width: 40,
        height: 44,
        child: Icon(
          icon,
          size: 22,
          color: onTap == null
              ? NLColors.secondaryLabel(context).withValues(alpha: 0.4)
              : NLColors.label(context),
        ),
      ),
    );
  }

  void _editAddress(BuildContext context, TabInfo tab) {
    final ctl = TextEditingController(text: tab.isBlank ? '' : tab.url);
    var query = '';
    showGlassSheet<void>(
      context,
      (sheet) => StatefulBuilder(
        builder: (sheet, setSheet) {
          final suggestions = <({String title, String url})>[
            for (final b in state.bookmarks)
              if (query.isEmpty ||
                  b.title.toLowerCase().contains(query) ||
                  b.url.toLowerCase().contains(query))
                (title: b.title, url: b.url),
            for (final h in state.history)
              if (query.isNotEmpty &&
                  (h.title.toLowerCase().contains(query) ||
                      h.url.toLowerCase().contains(query)))
                (title: h.title, url: h.url),
          ].take(6).toList();
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _SearchField(
                hint: state.t('searchOrTypeUrl'),
                controller: ctl,
                autofocus: true,
                onChanged: (v) => setSheet(() => query = v.toLowerCase()),
                onSubmitted: (v) {
                  Navigator.of(sheet).pop();
                  if (v.trim().isNotEmpty) state.navigateActive(v);
                },
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: _primaryButton(
                      sheet,
                      state.t('voiceSearch'),
                      () async {
                        Navigator.of(sheet).pop();
                        final text = await state.engine
                            .voiceSearch(
                              languageTag: state.lang == 'ar'
                                  ? 'ar-EG'
                                  : 'en-US',
                              prompt: state.t('voiceSearch'),
                            )
                            .catchError((_) => null);
                        if (text != null && text.trim().isNotEmpty) {
                          state.navigateActive(text.trim());
                        } else {
                          state.toast(state.t('voiceUnavailable'));
                        }
                      },
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: _primaryButton(sheet, state.t('scanQr'), () {
                      Navigator.of(sheet).pop();
                      unawaited(_scanQrAndOpen(context, state));
                    }),
                  ),
                ],
              ),
              if (suggestions.isNotEmpty) ...[
                SectionTitle(state.t('suggestions')),
                for (final s in suggestions)
                  SettingRow(
                    title: s.title,
                    subtitle: s.url,
                    icon: CupertinoIcons.globe,
                    onTap: () {
                      Navigator.of(sheet).pop();
                      state.navigateActive(s.url);
                    },
                  ),
              ],
            ],
          );
        },
      ),
    );
  }

  void _shieldPanel(BuildContext context, TabInfo tab) {
    final host = tab.host;
    showGlassSheet<void>(
      context,
      (sheet) => ListenableBuilder(
        listenable: state,
        builder: (sheet, _) {
          final rules = state.rulesFor(host);
          final cats = state.blockedCategories[host] ?? const {};
          Widget toggle(
            String key,
            String title,
            String? subtitle,
            IconData icon,
            Color color,
          ) => SettingRow(
            title: title,
            subtitle: subtitle,
            icon: icon,
            iconColor: color,
            trailing: IOSSwitch(
              value: rules[key] ?? false,
              onChanged: host.isEmpty
                  ? null
                  : (v) => unawaited(state.setSiteRule(host, key, v)),
            ),
          );
          return SingleChildScrollView(
            physics: nlPhysics,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Icon(
                      CupertinoIcons.shield_fill,
                      color: NLColors.green(sheet),
                      size: 28,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            state.t('shieldForSite'),
                            style: const TextStyle(
                              fontSize: 19,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          Text(
                            host.isEmpty ? tab.url : host,
                            style: TextStyle(
                              color: NLColors.secondaryLabel(sheet),
                            ),
                          ),
                        ],
                      ),
                    ),
                    Column(
                      children: [
                        Text(
                          '${state.blockedFor(host)}',
                          style: const TextStyle(
                            fontSize: 24,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        Text(
                          state.t('blockedOnSite'),
                          style: TextStyle(
                            fontSize: 11,
                            color: NLColors.secondaryLabel(sheet),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
                if (cats.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    children: [
                      for (final e in cats.entries)
                        Chip(
                          label: Text('${_categoryLabel(e.key)}: ${e.value}'),
                          visualDensity: VisualDensity.compact,
                        ),
                    ],
                  ),
                ],
                const SizedBox(height: 14),
                SettingGroup(
                  children: [
                    toggle(
                      'enabled',
                      state.t('shieldEnabled'),
                      null,
                      CupertinoIcons.shield_fill,
                      NLColors.green(sheet),
                    ),
                    toggle(
                      'aggressive',
                      state.t('aggressive'),
                      state.t('aggressiveHint'),
                      CupertinoIcons.bolt_fill,
                      NLColors.orange,
                    ),
                    toggle(
                      'cookies',
                      state.t('blockCookies'),
                      null,
                      CupertinoIcons.circle_grid_hex_fill,
                      NLColors.teal,
                    ),
                    toggle(
                      'scripts',
                      state.t('blockScripts'),
                      null,
                      CupertinoIcons.chevron_left_slash_chevron_right,
                      NLColors.red(sheet),
                    ),
                    toggle(
                      'dark',
                      state.t('darkModeSite'),
                      null,
                      CupertinoIcons.moon_fill,
                      NLColors.indigo,
                    ),
                    toggle(
                      'desktop',
                      state.t('desktopMode'),
                      null,
                      CupertinoIcons.desktopcomputer,
                      NLColors.purple,
                    ),
                    toggle(
                      'autoplay',
                      state.t('allowAutoplay'),
                      state.lang == 'ar'
                          ? 'إيقافه يمنع تشغيل الفيديو/الصوت تلقائيًا في هذا الموقع'
                          : 'Off blocks video/audio autoplay on this site',
                      CupertinoIcons.play_circle_fill,
                      NLColors.pink,
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                SettingGroup(
                  children: [
                    SettingRow(
                      title: state.t('sitePermissions'),
                      subtitle: host,
                      icon: CupertinoIcons.lock_shield_fill,
                      iconColor: NLColors.accent(sheet),
                      onTap: () {
                        Navigator.of(sheet).pop();
                        _push(context, SitePermissionsScreen(state: state));
                      },
                    ),
                    SettingRow(
                      title: state.t('zapElement'),
                      subtitle: state.t('zapHint'),
                      icon: CupertinoIcons.wand_rays,
                      iconColor: NLColors.pink,
                      onTap: () async {
                        Navigator.of(sheet).pop();
                        try {
                          await state.engine.shieldCommand('zapElement', {
                            'host': host,
                          });
                          state.toast(state.t('zapHint'));
                        } catch (e) {
                          state.toast('$e');
                        }
                      },
                    ),
                    SettingRow(
                      title: state.t('clearSiteData'),
                      icon: CupertinoIcons.trash_fill,
                      iconColor: NLColors.red(sheet),
                      destructive: true,
                      onTap: host.isEmpty
                          ? null
                          : () async {
                              final ok = await _confirm(
                                sheet,
                                state.t('clearSiteData'),
                                state.t('confirmClearSite'),
                              );
                              if (!ok) return;
                              try {
                                await state.engine.clearSiteData(host);
                                state.toast(state.t('siteDataCleared'));
                              } catch (e) {
                                state.toast('$e');
                              }
                              if (sheet.mounted) Navigator.of(sheet).pop();
                            },
                    ),
                  ],
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  String _categoryLabel(String category) => switch (category) {
    'ads' || 'ad' => state.t('catAds'),
    'trackers' || 'tracker' || 'tracking' => state.t('catTrackers'),
    _ => state.t('catOther'),
  };

  void _browserMenu(BuildContext context, TabInfo tab) {
    final rules = state.rulesFor(tab.host);
    showGlassSheet<void>(
      context,
      (sheet) => SingleChildScrollView(
        physics: nlPhysics,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              tab.title.isEmpty ? tab.url : tab.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
            ),
            Text(
              tab.url,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: NLColors.secondaryLabel(sheet)),
            ),
            const SizedBox(height: 14),
            SettingGroup(
              children: [
                SettingRow(
                  title: state.t('bookmark'),
                  icon: state.isBookmarked(tab.url)
                      ? CupertinoIcons.bookmark_fill
                      : CupertinoIcons.bookmark,
                  iconColor: NLColors.orange,
                  trailing: IOSSwitch(
                    value: state.isBookmarked(tab.url),
                    onChanged: tab.isBlank
                        ? null
                        : (_) => state.toggleBookmark(tab.title, tab.url),
                  ),
                ),
                SettingRow(
                  title: state.t('pinThisSite'),
                  icon: CupertinoIcons.pin_fill,
                  iconColor: NLColors.pink,
                  onTap: tab.isBlank
                      ? null
                      : () {
                          Navigator.of(sheet).pop();
                          state.addPinned(tab.title, tab.url);
                        },
                ),
                SettingRow(
                  title: state.t('share'),
                  icon: CupertinoIcons.share,
                  iconColor: NLColors.accent(sheet),
                  onTap: tab.isBlank
                      ? null
                      : () {
                          Navigator.of(sheet).pop();
                          unawaited(
                            state.engine.shareText(tab.url).catchError((_) {}),
                          );
                        },
                ),
                SettingRow(
                  title: state.t('copyLink'),
                  icon: CupertinoIcons.doc_on_doc,
                  iconColor: NLColors.teal,
                  onTap: tab.isBlank
                      ? null
                      : () async {
                          await Clipboard.setData(ClipboardData(text: tab.url));
                          if (sheet.mounted) Navigator.of(sheet).pop();
                          state.toast(state.t('linkCopied'));
                        },
                ),
                SettingRow(
                  title: state.t('findInPage'),
                  icon: CupertinoIcons.search,
                  iconColor: NLColors.indigo,
                  onTap: () {
                    Navigator.of(sheet).pop();
                    _findInPage(context);
                  },
                ),
              ],
            ),
            const SizedBox(height: 12),
            SettingGroup(
              children: [
                SettingRow(
                  title: state.t('pip'),
                  subtitle: tab.mediaPlaying
                      ? tab.mediaTitle
                      : _v11(
                          state,
                          'Play a video first, then use PiP',
                          'شغّل فيديو أولًا ثم استخدم صورة داخل صورة',
                        ),
                  icon: CupertinoIcons.rectangle_on_rectangle,
                  iconColor: NLColors.pink,
                  onTap: tab.isBlank
                      ? null
                      : () async {
                          Navigator.of(sheet).pop();
                          try {
                            final ok = await state.engine.requestPip(tab.id);
                            if (!ok) {
                              state.toast(
                                _v11(
                                  state,
                                  'No playing video found for PiP',
                                  'لا يوجد فيديو يعمل لصورة داخل صورة',
                                ),
                              );
                            }
                          } catch (e) {
                            state.toast('$e');
                          }
                        },
                ),
                SettingRow(
                  title: state.t('saveOffline'),
                  subtitle: _v11(
                    state,
                    'PDF snapshot readable without internet',
                    'نسخة PDF تُقرأ دون إنترنت',
                  ),
                  icon: CupertinoIcons.arrow_down_doc_fill,
                  iconColor: NLColors.orange,
                  onTap: tab.isBlank
                      ? null
                      : () async {
                          Navigator.of(sheet).pop();
                          try {
                            final result = await state.engine.savePagePdf(
                              tab.id,
                              destination: 'offline',
                            );
                            final path =
                                result['localPath']?.toString() ??
                                result['path']?.toString() ??
                                '';
                            if (path.isEmpty) throw StateError('empty path');
                            state.addOfflinePage(
                              OfflinePage(
                                url: tab.url,
                                title: tab.title.isEmpty ? tab.host : tab.title,
                                path: path,
                                sizeBytes:
                                    (result['sizeBytes'] as num?)?.toInt() ?? 0,
                                savedAtMs:
                                    DateTime.now().millisecondsSinceEpoch,
                              ),
                            );
                            state.toast(state.t('saved'));
                            if (context.mounted) {
                              _push(context, OfflinePagesScreen(state: state));
                            }
                          } catch (e) {
                            state.toast('${state.t('failed')}: $e');
                          }
                        },
                ),
                SettingRow(
                  title: state.t('savePdf'),
                  icon: CupertinoIcons.doc_fill,
                  iconColor: NLColors.red(sheet),
                  onTap: tab.isBlank
                      ? null
                      : () async {
                          Navigator.of(sheet).pop();
                          try {
                            await state.engine.savePagePdf(
                              tab.id,
                              destination: 'downloads',
                            );
                            state.toast(state.t('saved'));
                          } catch (e) {
                            state.toast('${state.t('failed')}: $e');
                          }
                        },
                ),
                SettingRow(
                  title: state.t('printPage'),
                  icon: CupertinoIcons.printer_fill,
                  iconColor: NLColors.secondaryLabel(sheet),
                  onTap: tab.isBlank
                      ? null
                      : () async {
                          Navigator.of(sheet).pop();
                          try {
                            await state.engine.printPage(
                              tab.id,
                              title: tab.title,
                            );
                          } catch (e) {
                            state.toast('${state.t('failed')}: $e');
                          }
                        },
                ),
                SettingRow(
                  title: state.t('fullScreenshot'),
                  icon: CupertinoIcons.camera_fill,
                  iconColor: NLColors.teal,
                  onTap: tab.isBlank
                      ? null
                      : () async {
                          Navigator.of(sheet).pop();
                          try {
                            final result = await state.engine
                                .fullPageScreenshot(tab.id);
                            state.toast(
                              '${state.t('saved')}: ${result['filename'] ?? ''}',
                            );
                          } catch (e) {
                            state.toast('${state.t('failed')}: $e');
                          }
                        },
                ),
                SettingRow(
                  title: state.t('translatePage'),
                  subtitle: _v11(
                    state,
                    'On-device after model download',
                    'على الجهاز بعد تنزيل النموذج',
                  ),
                  icon: CupertinoIcons.globe,
                  iconColor: NLColors.accent(sheet),
                  onTap: tab.isBlank
                      ? null
                      : () {
                          Navigator.of(sheet).pop();
                          unawaited(showTranslationSheet(context, state, tab));
                        },
                ),
                SettingRow(
                  title: state.t('addToHome'),
                  subtitle: state.t('shortcutNote'),
                  icon: CupertinoIcons.plus_app_fill,
                  iconColor: NLColors.green(sheet),
                  onTap: tab.isBlank
                      ? null
                      : () async {
                          Navigator.of(sheet).pop();
                          try {
                            final result = await state.engine.addHomeShortcut(
                              url: tab.url,
                              title: tab.title.isEmpty ? tab.host : tab.title,
                              letter: (tab.title.isEmpty ? tab.host : tab.title)
                                  .characters
                                  .firstOrNull,
                            );
                            state.toast(
                              result['ok'] == true
                                  ? _v11(
                                      state,
                                      'Shortcut requested',
                                      'تم طلب الاختصار',
                                    )
                                  : _v11(
                                      state,
                                      'Launcher does not support pinned shortcuts',
                                      'المشغّل لا يدعم الاختصارات المثبتة',
                                    ),
                            );
                          } catch (e) {
                            state.toast('${state.t('failed')}: $e');
                          }
                        },
                ),
                SettingRow(
                  title: state.t('sendTab'),
                  icon: CupertinoIcons.paperplane_fill,
                  iconColor: NLColors.indigo,
                  onTap: tab.isBlank
                      ? null
                      : () {
                          Navigator.of(sheet).pop();
                          _push(context, SendReceiveTabScreen(state: state));
                        },
                ),
              ],
            ),
            const SizedBox(height: 12),
            SettingGroup(
              children: [
                SettingRow(
                  title: state.t('desktopMode'),
                  icon: CupertinoIcons.desktopcomputer,
                  iconColor: NLColors.purple,
                  trailing: IOSSwitch(
                    value: rules['desktop'] ?? false,
                    onChanged: tab.host.isEmpty
                        ? null
                        : (v) => unawaited(
                            state.setSiteRule(tab.host, 'desktop', v),
                          ),
                  ),
                ),
                SettingRow(
                  title: state.t('darkModeSite'),
                  icon: CupertinoIcons.moon_fill,
                  iconColor: NLColors.indigo,
                  trailing: IOSSwitch(
                    value: rules['dark'] ?? false,
                    onChanged: tab.host.isEmpty
                        ? null
                        : (v) =>
                              unawaited(state.setSiteRule(tab.host, 'dark', v)),
                  ),
                ),
                SettingRow(
                  title: state.t('mediaOnPage'),
                  subtitle: '${tab.mediaItems.length}',
                  icon: CupertinoIcons.play_rectangle_fill,
                  iconColor: NLColors.red(sheet),
                  onTap: () {
                    Navigator.of(sheet).pop();
                    unawaited(showMediaDownloadSheet(context, state, tab));
                  },
                ),
                SettingRow(
                  title: state.splitTabId == null
                      ? state.t('splitScreen')
                      : state.t('closeSplit'),
                  subtitle: state.splitTab == null
                      ? state.t('chooseSplitTab')
                      : (state.splitTab!.title.isEmpty
                            ? state.splitTab!.url
                            : state.splitTab!.title),
                  icon: CupertinoIcons.rectangle_split_3x1_fill,
                  iconColor: NLColors.teal,
                  onTap: () {
                    Navigator.of(sheet).pop();
                    if (state.splitTabId != null) {
                      state.setSplitTab(null);
                    } else {
                      _chooseSplitTab(context, tab);
                    }
                  },
                ),
                SettingRow(
                  title: state.t('verticalTabs'),
                  icon: CupertinoIcons.sidebar_left,
                  iconColor: NLColors.indigo,
                  trailing: IOSSwitch(
                    value: state.verticalTabs,
                    onChanged: (v) => unawaited(state.setVerticalTabs(v)),
                  ),
                ),
                SettingRow(
                  title: state.t('sitePermissions'),
                  subtitle: tab.host,
                  icon: CupertinoIcons.lock_shield_fill,
                  iconColor: NLColors.accent(sheet),
                  onTap: () {
                    Navigator.of(sheet).pop();
                    _push(context, SitePermissionsScreen(state: state));
                  },
                ),
                SettingRow(
                  title: state.t('downloads'),
                  icon: CupertinoIcons.arrow_down_circle_fill,
                  iconColor: NLColors.green(sheet),
                  onTap: () {
                    Navigator.of(sheet).pop();
                    _push(context, DownloadsScreen(state: state));
                  },
                ),
                SettingRow(
                  title: state.t('home'),
                  icon: CupertinoIcons.house_fill,
                  iconColor: NLColors.accent(sheet),
                  onTap: () {
                    Navigator.of(sheet).pop();
                    Navigator.of(context).popUntil((r) => r.isFirst);
                  },
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  void _chooseSplitTab(BuildContext context, TabInfo current) {
    final others = state.tabs.where((t) => t.id != current.id).toList();
    if (others.isEmpty) {
      state.openTab('');
      state.setSplitTab(state.activeTabId);
      unawaited(state.activateTab(current.id));
      return;
    }
    showGlassSheet<void>(
      context,
      (sheet) => SingleChildScrollView(
        physics: nlPhysics,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              state.t('chooseSplitTab'),
              style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 12),
            for (final tab in others)
              SettingRow(
                title: tab.title.isEmpty ? tab.url : tab.title,
                subtitle: tab.sleeping ? state.t('sleeping') : tab.host,
                icon: tab.sleeping
                    ? CupertinoIcons.moon_zzz_fill
                    : CupertinoIcons.globe,
                onTap: () {
                  Navigator.of(sheet).pop();
                  state.setSplitTab(tab.id);
                  unawaited(state.activateTab(current.id));
                },
              ),
          ],
        ),
      ),
    );
  }

  void _findInPage(BuildContext context) {
    final ctl = TextEditingController();
    showGlassSheet<void>(
      context,
      (sheet) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            state.t('findInPage'),
            style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 14),
          _sheetField(sheet, state.t('find'), ctl, autofocus: true),
          const SizedBox(height: 16),
          _primaryButton(sheet, state.t('find'), () async {
            final q = ctl.text.trim();
            if (q.isEmpty) return;
            Navigator.of(sheet).pop();
            try {
              final result = await state.engine.evalActive(
                '(()=>{const q=${jsonEncode(q)};'
                'window.getSelection()?.removeAllRanges();'
                'return JSON.stringify({found:window.find(q)});})()',
              );
              final found = result != null && result.contains('true');
              if (!found) state.toast(state.t('notFound'));
            } catch (e) {
              state.toast('$e');
            }
          }),
        ],
      ),
    );
  }
}

Future<bool> _confirm(BuildContext context, String title, String body) async {
  final result = await showCupertinoDialog<bool>(
    context: context,
    builder: (dialog) => CupertinoAlertDialog(
      title: Text(title),
      content: Text(body),
      actions: [
        CupertinoDialogAction(
          onPressed: () => Navigator.of(dialog).pop(false),
          child: const Text('✕'),
        ),
        CupertinoDialogAction(
          isDestructiveAction: true,
          onPressed: () => Navigator.of(dialog).pop(true),
          child: const Icon(CupertinoIcons.trash),
        ),
      ],
    ),
  );
  return result ?? false;
}

// --------------------------------------------------------------------- Tabs
class TabsScreen extends StatefulWidget {
  const TabsScreen({super.key, required this.state, this.inBrowser = false});
  final BrowserState state;
  final bool inBrowser;

  @override
  State<TabsScreen> createState() => _TabsScreenState();
}

class _TabsScreenState extends State<TabsScreen> {
  String _filter = 'all'; // all | private | container name
  String _query = '';

  BrowserState get state => widget.state;

  void _tabsMenu(BuildContext context) {
    showGlassSheet<void>(
      context,
      (sheet) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SettingRow(
            title: state.t('closeAllTabs'),
            subtitle: state.t('closeAllTabsNote'),
            icon: CupertinoIcons.xmark_circle_fill,
            iconColor: NLColors.red(sheet),
            destructive: true,
            onTap: () {
              Navigator.of(sheet).pop();
              _confirmCloseAll(context);
            },
          ),
        ],
      ),
    );
  }

  void _confirmCloseAll(BuildContext context) {
    showGlassSheet<void>(
      context,
      (sheet) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            state.t('closeAllTabs'),
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 8),
          Text(state.t('closeAllTabsNote')),
          const SizedBox(height: 16),
          SettingRow(
            title: state.t('closeAllTabs'),
            icon: CupertinoIcons.xmark_circle_fill,
            iconColor: NLColors.red(sheet),
            destructive: true,
            onTap: () {
              Navigator.of(sheet).pop();
              state.closeAllNormalTabs();
            },
          ),
          SettingRow(
            title: state.t('cancel'),
            icon: CupertinoIcons.arrow_uturn_left,
            iconColor: NLColors.accent(sheet),
            onTap: () => Navigator.of(sheet).pop(),
          ),
        ],
      ),
    );
  }

  void _openTab(TabInfo tab) {
    unawaited(state.activateTab(tab.id));
    if (widget.inBrowser) {
      Navigator.of(context).pop();
    } else {
      pushBrowser(context, state);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: state,
      builder: (context, _) {
        final visible = state.tabs.where((tab) {
          final filterOk = switch (_filter) {
            'all' => true,
            'private' => tab.private,
            _ => tab.container == _filter,
          };
          final q = _query.toLowerCase();
          final queryOk =
              q.isEmpty ||
              tab.title.toLowerCase().contains(q) ||
              tab.url.toLowerCase().contains(q);
          return filterOk && queryOk;
        }).toList();
        final groups = <String, List<TabInfo>>{};
        for (final tab in visible) {
          groups.putIfAbsent(tab.group ?? '', () => []).add(tab);
        }
        final groupNames = groups.keys.toList()
          ..sort((a, b) => a.isEmpty ? 1 : (b.isEmpty ? -1 : a.compareTo(b)));

        return _Page(
          title: state.t('tabs'),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Pressable(
                onTap: () {
                  state.openTab('', private: true);
                  if (widget.inBrowser) {
                    Navigator.of(context).pop();
                  } else {
                    pushBrowser(context, state);
                  }
                },
                child: GlassSurface(
                  radius: 22,
                  padding: const EdgeInsets.all(10),
                  child: Icon(
                    CupertinoIcons.eye_slash_fill,
                    size: 22,
                    color: NLColors.purple,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Pressable(
                onTap: () {
                  state.openTab('');
                  if (widget.inBrowser) {
                    Navigator.of(context).pop();
                  } else {
                    pushBrowser(context, state);
                  }
                },
                child: GlassSurface(
                  radius: 22,
                  padding: const EdgeInsets.all(10),
                  child: Icon(
                    CupertinoIcons.add,
                    size: 22,
                    color: NLColors.accent(context),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Pressable(
                onTap: () => _tabsMenu(context),
                child: GlassSurface(
                  radius: 22,
                  padding: const EdgeInsets.all(10),
                  child: Icon(
                    CupertinoIcons.ellipsis_vertical,
                    size: 22,
                    color: NLColors.label(context),
                  ),
                ),
              ),
            ],
          ),
          child: ListView(
            physics: nlPhysics,
            padding: EdgeInsets.fromLTRB(
              16,
              8,
              16,
              widget.inBrowser ? 40 : 120,
            ),
            children: [
              _SearchField(
                hint: state.t('searchTabs'),
                onChanged: (v) => setState(() => _query = v),
                onSubmitted: (_) {},
              ),
              if (state.crashRecovered) ...[
                const SizedBox(height: 12),
                GlassCard(
                  child: Row(
                    children: [
                      Icon(
                        CupertinoIcons.arrow_counterclockwise_circle_fill,
                        color: NLColors.green(context),
                      ),
                      const SizedBox(width: 10),
                      Expanded(child: Text(state.t('sessionRestored'))),
                      Pressable(
                        onTap: () =>
                            setState(() => state.crashRecovered = false),
                        child: const Icon(CupertinoIcons.xmark_circle_fill),
                      ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 14),
              SizedBox(
                height: 40,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  physics: nlPhysics,
                  children: [
                    _filterChip(context, 'all', state.t('allTabs'), null),
                    _filterChip(
                      context,
                      'private',
                      state.t('private'),
                      NLColors.purple,
                    ),
                    for (final c in state.containers)
                      _filterChip(context, c.name, c.name, Color(c.color)),
                  ],
                ),
              ),
              if (visible.isEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 60),
                  child: Text(
                    state.t('noTabs'),
                    textAlign: TextAlign.center,
                    style: TextStyle(color: NLColors.secondaryLabel(context)),
                  ),
                ),
              for (final name in groupNames) ...[
                if (name.isNotEmpty || groupNames.length > 1)
                  SectionTitle(name.isEmpty ? state.t('ungrouped') : name),
                GridView.builder(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 2,
                    mainAxisSpacing: 12,
                    crossAxisSpacing: 12,
                    childAspectRatio: 1.05,
                  ),
                  itemCount: groups[name]!.length,
                  itemBuilder: (context, i) => StaggerIn(
                    index: i,
                    child: _tabCard(context, groups[name]![i]),
                  ),
                ),
              ],
              if (state.recentlyClosed.isNotEmpty) ...[
                SectionTitle(
                  state.t('recentlyClosed'),
                  trailing: Pressable(
                    onTap: state.clearRecentlyClosed,
                    child: Text(
                      state.t('clearRecentlyClosed'),
                      style: TextStyle(color: NLColors.accent(context)),
                    ),
                  ),
                ),
                SettingGroup(
                  children: [
                    for (final tab in state.recentlyClosed)
                      SettingRow(
                        title: tab.title.isEmpty ? tab.url : tab.title,
                        subtitle: tab.url,
                        icon: CupertinoIcons.arrow_counterclockwise,
                        iconColor: NLColors.teal,
                        trailing: Icon(
                          CupertinoIcons.add_circled,
                          color: NLColors.accent(context),
                        ),
                        onTap: () {
                          state.restoreClosed(tab);
                          if (widget.inBrowser) {
                            Navigator.of(context).pop();
                          } else {
                            pushBrowser(context, state);
                          }
                        },
                      ),
                  ],
                ),
              ],
            ],
          ),
        );
      },
    );
  }

  Widget _filterChip(
    BuildContext context,
    String value,
    String label,
    Color? dot,
  ) {
    final selected = _filter == value;
    return Padding(
      padding: const EdgeInsetsDirectional.only(end: 8),
      child: Pressable(
        onTap: () => setState(() => _filter = value),
        child: AnimatedContainer(
          duration: NLSpring.fast,
          curve: NLSpring.pop,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
          decoration: BoxDecoration(
            color: selected
                ? NLColors.accent(context)
                : NLColors.fieldFill(context),
            borderRadius: BorderRadius.circular(20),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (dot != null) ...[
                Container(
                  width: 9,
                  height: 9,
                  decoration: BoxDecoration(color: dot, shape: BoxShape.circle),
                ),
                const SizedBox(width: 7),
              ],
              Text(
                label,
                style: TextStyle(
                  color: selected ? Colors.white : NLColors.label(context),
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _tabCard(BuildContext context, TabInfo tab) {
    final isActive = tab.id == state.activeTabId;
    return Pressable(
      onTap: () => _openTab(tab),
      onLongPress: () => _tabMenu(context, tab),
      child: Container(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: isActive ? NLColors.accent(context) : Colors.transparent,
            width: 2,
          ),
        ),
        child: GlassCard(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  _favicon(
                    context,
                    tab.url,
                    tab.title,
                    size: 38,
                    tint: tab.private
                        ? NLColors.purple
                        : (tab.container != null
                              ? state.containerColor(tab.container)
                              : null),
                  ),
                  const Spacer(),
                  if (tab.sleeping)
                    Icon(
                      CupertinoIcons.moon_zzz_fill,
                      size: 18,
                      color: NLColors.secondaryLabel(context),
                    ),
                  if (tab.id == state.splitTabId)
                    const Icon(
                      CupertinoIcons.rectangle_split_3x1_fill,
                      size: 18,
                      color: NLColors.teal,
                    ),
                  if (tab.private)
                    const Icon(
                      CupertinoIcons.eye_slash_fill,
                      size: 18,
                      color: NLColors.purple,
                    ),
                  if (tab.container != null)
                    Container(
                      width: 10,
                      height: 10,
                      margin: const EdgeInsetsDirectional.only(start: 6),
                      decoration: BoxDecoration(
                        color: state.containerColor(tab.container),
                        shape: BoxShape.circle,
                      ),
                    ),
                  Pressable(
                    onTap: () => state.closeTab(tab.id),
                    child: Padding(
                      padding: const EdgeInsetsDirectional.only(start: 8),
                      child: Icon(
                        CupertinoIcons.xmark_circle_fill,
                        size: 22,
                        color: NLColors.secondaryLabel(context),
                      ),
                    ),
                  ),
                ],
              ),
              const Spacer(),
              Text(
                tab.title.isEmpty
                    ? (tab.isBlank ? state.t('newTab') : tab.host)
                    : tab.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 3),
              Text(
                tab.sleeping ? '${state.t('sleeping')} · ${tab.url}' : tab.url,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12,
                  color: NLColors.secondaryLabel(context),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _tabMenu(BuildContext context, TabInfo tab) {
    showGlassSheet<void>(
      context,
      (sheet) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            tab.title.isEmpty ? tab.url : tab.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 12),
          SettingRow(
            title: state.t('duplicateTab'),
            icon: CupertinoIcons.doc_on_doc_fill,
            iconColor: NLColors.teal,
            onTap: () {
              Navigator.of(sheet).pop();
              state.duplicateTab(tab.id);
            },
          ),
          SettingRow(
            title: state.t('moveToGroup'),
            subtitle: tab.group,
            icon: CupertinoIcons.folder_fill,
            iconColor: NLColors.orange,
            onTap: () {
              Navigator.of(sheet).pop();
              _groupDialog(context, tab);
            },
          ),
          SettingRow(
            title: state.t('moveToContainer'),
            subtitle: tab.container ?? state.t('noContainer'),
            icon: CupertinoIcons.square_stack_3d_down_right_fill,
            iconColor: NLColors.purple,
            onTap: () {
              Navigator.of(sheet).pop();
              _containerSheet(context, tab);
            },
          ),
          SettingRow(
            title: state.splitTabId == tab.id
                ? state.t('closeSplit')
                : state.t('splitScreen'),
            icon: CupertinoIcons.rectangle_split_3x1_fill,
            iconColor: NLColors.teal,
            onTap: () {
              Navigator.of(sheet).pop();
              if (state.splitTabId == tab.id) {
                state.setSplitTab(null);
              } else if (tab.id == state.activeTabId) {
                state.toast(state.t('chooseSplitTab'));
              } else {
                state.setSplitTab(tab.id);
              }
            },
          ),
          SettingRow(
            title: tab.sleeping ? state.t('wakeTab') : state.t('sleepNow'),
            icon: CupertinoIcons.moon_zzz_fill,
            iconColor: NLColors.indigo,
            onTap: tab.id == state.activeTabId && !tab.sleeping
                ? null
                : () {
                    Navigator.of(sheet).pop();
                    if (tab.sleeping) {
                      _openTab(tab);
                    } else {
                      unawaited(state.sleepTab(tab.id));
                    }
                  },
          ),
          SettingRow(
            title: state.t('sendTab'),
            icon: CupertinoIcons.paperplane_fill,
            iconColor: NLColors.accent(sheet),
            onTap: tab.isBlank
                ? null
                : () {
                    Navigator.of(sheet).pop();
                    unawaited(state.activateTab(tab.id));
                    _push(context, SendReceiveTabScreen(state: state));
                  },
          ),
          SettingRow(
            title: state.t('closeTab'),
            icon: CupertinoIcons.xmark_circle_fill,
            iconColor: NLColors.red(sheet),
            destructive: true,
            onTap: () {
              Navigator.of(sheet).pop();
              state.closeTab(tab.id);
            },
          ),
        ],
      ),
    );
  }

  void _groupDialog(BuildContext context, TabInfo tab) {
    final ctl = TextEditingController(text: tab.group ?? '');
    final existing = state.tabs
        .map((e) => e.group)
        .whereType<String>()
        .toSet()
        .toList();
    showGlassSheet<void>(
      context,
      (sheet) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            state.t('moveToGroup'),
            style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 14),
          _sheetField(sheet, state.t('groupName'), ctl, autofocus: true),
          if (existing.isNotEmpty) ...[
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              children: [
                for (final g in existing)
                  Pressable(
                    onTap: () {
                      state.setTabGroup(tab.id, g);
                      Navigator.of(sheet).pop();
                    },
                    child: Chip(label: Text(g)),
                  ),
              ],
            ),
          ],
          const SizedBox(height: 16),
          _primaryButton(sheet, state.t('save'), () {
            state.setTabGroup(tab.id, ctl.text);
            Navigator.of(sheet).pop();
          }),
        ],
      ),
    );
  }

  void _containerSheet(BuildContext context, TabInfo tab) {
    showGlassSheet<void>(
      context,
      (sheet) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            state.t('moveToContainer'),
            style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 12),
          SettingRow(
            title: state.t('noContainer'),
            icon: CupertinoIcons.circle,
            iconColor: NLColors.secondaryLabel(sheet),
            trailing: tab.container == null
                ? Icon(CupertinoIcons.checkmark, color: NLColors.accent(sheet))
                : null,
            onTap: () {
              Navigator.of(sheet).pop();
              unawaited(state.setTabContainer(tab.id, null));
            },
          ),
          for (final c in state.containers)
            SettingRow(
              title: c.name,
              icon: CupertinoIcons.square_stack_3d_down_right_fill,
              iconColor: Color(c.color),
              trailing: tab.container == c.name
                  ? Icon(
                      CupertinoIcons.checkmark,
                      color: NLColors.accent(sheet),
                    )
                  : null,
              onTap: () {
                Navigator.of(sheet).pop();
                unawaited(state.setTabContainer(tab.id, c.name));
              },
            ),
        ],
      ),
    );
  }
}

// ------------------------------------------------------------------ Library
class LibraryScreen extends StatefulWidget {
  const LibraryScreen({
    super.key,
    required this.state,
    this.initialSegment = 0,
  });
  final BrowserState state;
  final int initialSegment;

  @override
  State<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends State<LibraryScreen> {
  late int _segment = widget.initialSegment; // 0 bookmarks, 1 history
  String _query = '';

  BrowserState get state => widget.state;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: state,
      builder: (context, _) {
        final q = _query.toLowerCase();
        final bookmarks = state.bookmarks
            .where(
              (b) =>
                  q.isEmpty ||
                  b.title.toLowerCase().contains(q) ||
                  b.url.toLowerCase().contains(q),
            )
            .toList();
        final history = state.history
            .where(
              (h) =>
                  q.isEmpty ||
                  h.title.toLowerCase().contains(q) ||
                  h.url.toLowerCase().contains(q),
            )
            .toList();
        return _Page(
          title: state.t('library'),
          trailing: _segment == 0
              ? Pressable(
                  onTap: _addBookmarkDialog,
                  child: GlassSurface(
                    radius: 22,
                    padding: const EdgeInsets.all(10),
                    child: Icon(
                      CupertinoIcons.add,
                      size: 22,
                      color: NLColors.accent(context),
                    ),
                  ),
                )
              : Pressable(
                  onTap: () async {
                    final ok = await _confirm(
                      context,
                      state.t('clearHistory'),
                      state.t('confirmClearAll'),
                    );
                    if (ok) state.clearHistory();
                  },
                  child: GlassSurface(
                    radius: 22,
                    padding: const EdgeInsets.all(10),
                    child: Icon(
                      CupertinoIcons.trash_fill,
                      size: 22,
                      color: NLColors.red(context),
                    ),
                  ),
                ),
          child: ListView(
            physics: nlPhysics,
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 120),
            children: [
              CupertinoSlidingSegmentedControl<int>(
                groupValue: _segment,
                onValueChanged: (v) => setState(() => _segment = v ?? 0),
                children: {
                  0: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Text(state.t('bookmarks')),
                  ),
                  1: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Text(state.t('history')),
                  ),
                },
              ),
              const SizedBox(height: 14),
              _SearchField(
                hint: _segment == 0
                    ? state.t('searchBookmarks')
                    : state.t('searchHistory'),
                onChanged: (v) => setState(() => _query = v),
                onSubmitted: (_) {},
              ),
              const SizedBox(height: 16),
              if (_segment == 0)
                bookmarks.isEmpty
                    ? _empty(context, state.t('noBookmarks'))
                    : SettingGroup(
                        children: [
                          for (final b in bookmarks)
                            SettingRow(
                              title: b.title,
                              subtitle: b.url,
                              icon: CupertinoIcons.bookmark_fill,
                              iconColor: NLColors.orange,
                              trailing: Pressable(
                                onTap: () => state.removeBookmark(b),
                                child: Icon(
                                  CupertinoIcons.trash,
                                  size: 20,
                                  color: NLColors.red(context),
                                ),
                              ),
                              onTap: () {
                                state.openTab(b.url);
                                pushBrowser(context, state);
                              },
                            ),
                        ],
                      )
              else
                history.isEmpty
                    ? _empty(context, state.t('noHistory'))
                    : SettingGroup(
                        children: [
                          for (final h in history)
                            SettingRow(
                              title: h.title,
                              subtitle: h.url,
                              icon: CupertinoIcons.clock_fill,
                              iconColor: NLColors.teal,
                              trailing: Pressable(
                                onTap: () => state.removeHistory(h),
                                child: Icon(
                                  CupertinoIcons.trash,
                                  size: 20,
                                  color: NLColors.red(context),
                                ),
                              ),
                              onTap: () {
                                state.openTab(h.url);
                                pushBrowser(context, state);
                              },
                            ),
                        ],
                      ),
            ],
          ),
        );
      },
    );
  }

  Widget _empty(BuildContext context, String text) => Padding(
    padding: const EdgeInsets.only(top: 60),
    child: Text(
      text,
      textAlign: TextAlign.center,
      style: TextStyle(color: NLColors.secondaryLabel(context)),
    ),
  );

  void _addBookmarkDialog() {
    final titleCtl = TextEditingController();
    final urlCtl = TextEditingController();
    showGlassSheet<void>(
      context,
      (sheet) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            state.t('addBookmark'),
            style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 14),
          _sheetField(sheet, state.t('siteTitle'), titleCtl),
          const SizedBox(height: 10),
          _sheetField(sheet, state.t('siteUrl'), urlCtl, url: true),
          const SizedBox(height: 16),
          _primaryButton(sheet, state.t('add'), () {
            if (urlCtl.text.trim().isEmpty) return;
            state.addBookmark(titleCtl.text.trim(), urlCtl.text.trim());
            Navigator.of(sheet).pop();
          }),
        ],
      ),
    );
  }
}

// --------------------------------------------------------------------- More
class MoreScreen extends StatelessWidget {
  const MoreScreen({super.key, required this.state});
  final BrowserState state;

  @override
  Widget build(BuildContext context) {
    final items = <({String title, IconData icon, Color color, Widget screen})>[
      (
        title: state.t('mail'),
        icon: CupertinoIcons.envelope_fill,
        color: NLColors.teal,
        screen: MailScreen(state: state),
      ),
      (
        title: state.t('ai'),
        icon: CupertinoIcons.sparkles,
        color: NLColors.indigo,
        screen: AiScreen(state: state),
      ),
      (
        title: state.t('passwords'),
        icon: CupertinoIcons.lock_fill,
        color: NLColors.orange,
        screen: PasswordsScreen(state: state),
      ),
      (
        title: state.t('sync'),
        icon: CupertinoIcons.arrow_2_circlepath,
        color: NLColors.accent(context),
        screen: SyncScreen(state: state),
      ),
      (
        title: state.t('playlist'),
        icon: CupertinoIcons.music_note_list,
        color: NLColors.pink,
        screen: PlaylistScreen(state: state),
      ),
      (
        title: state.t('downloads'),
        icon: CupertinoIcons.arrow_down_circle_fill,
        color: NLColors.green(context),
        screen: DownloadsScreen(state: state),
      ),
      (
        title: state.t('addons'),
        icon: CupertinoIcons.square_grid_2x2_fill,
        color: NLColors.purple,
        screen: AddonsScreen(state: state),
      ),
      (
        title: state.t('containers'),
        icon: CupertinoIcons.square_stack_3d_down_right_fill,
        color: NLColors.teal,
        screen: ContainersScreen(state: state),
      ),
      (
        title: state.t('userscripts'),
        icon: CupertinoIcons.chevron_left_slash_chevron_right,
        color: NLColors.indigo,
        screen: UserscriptsScreen(state: state),
      ),
      (
        title: state.t('offlinePages'),
        icon: CupertinoIcons.arrow_down_doc_fill,
        color: NLColors.orange,
        screen: OfflinePagesScreen(state: state),
      ),
      (
        title: state.t('importData'),
        icon: CupertinoIcons.square_arrow_down_fill,
        color: NLColors.green(context),
        screen: ImportDataScreen(state: state),
      ),
      (
        title: state.t('sitePermissions'),
        icon: CupertinoIcons.lock_shield_fill,
        color: NLColors.accent(context),
        screen: SitePermissionsScreen(state: state),
      ),
      (
        title: state.t('sendTab'),
        icon: CupertinoIcons.paperplane_fill,
        color: NLColors.indigo,
        screen: SendReceiveTabScreen(state: state),
      ),
      (
        title: state.t('autofill'),
        icon: CupertinoIcons.textbox,
        color: NLColors.teal,
        screen: AutofillScreen(state: state),
      ),
      (
        title: state.lang == 'ar' ? 'VPN / بروكسي V2Ray' : 'VPN / V2Ray proxy',
        icon: CupertinoIcons.shield_lefthalf_fill,
        color: NLColors.teal,
        screen: VpnScreen(state: state),
      ),
    ];
    return _Page(
      title: state.t('more'),
      child: ListView(
        physics: nlPhysics,
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 120),
        children: [
          StaggerIn(
            index: 0,
            child: SettingGroup(
              children: [
                for (final item in items)
                  SettingRow(
                    title: item.title,
                    icon: item.icon,
                    iconColor: item.color,
                    onTap: () => _push(context, item.screen),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ----------------------------------------------------------------- Settings
class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key, required this.state});
  final BrowserState state;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  bool? _isDefault;
  bool _checkingUpdate = false;
  String? _updateStatus;
  String? _availableVersion;
  String? _fullApkUrl;

  BrowserState get state => widget.state;

  @override
  void initState() {
    super.initState();
    unawaited(_refreshDefault());
  }

  Future<void> _refreshDefault() async {
    try {
      final v = await state.engine.isDefaultBrowser();
      if (mounted) setState(() => _isDefault = v);
    } catch (_) {
      if (mounted) setState(() => _isDefault = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: state,
      builder: (context, _) => _Page(
        title: state.t('settings'),
        child: ListView(
          physics: nlPhysics,
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 120),
          children: [
            SectionTitle(state.t('general')),
            SettingGroup(
              children: [
                SettingRow(
                  title: state.t('language'),
                  icon: CupertinoIcons.globe,
                  iconColor: NLColors.accent(context),
                  subtitle: switch (state.langSetting) {
                    'ar' => 'العربية',
                    'en' => 'English',
                    _ => state.t('langAuto'),
                  },
                  onTap: () => _choiceSheet(
                    title: state.t('language'),
                    options: [
                      ('auto', state.t('langAuto')),
                      ('ar', 'العربية'),
                      ('en', 'English'),
                    ],
                    current: state.langSetting,
                    onPick: (v) => unawaited(state.setLangSetting(v)),
                  ),
                ),
                SettingRow(
                  title: state.t('searchEngine'),
                  icon: CupertinoIcons.search,
                  iconColor: NLColors.orange,
                  subtitle: searchEngineById(state.searchEngine).label,
                  onTap: () => _choiceSheet(
                    title: state.t('searchEngine'),
                    options: [
                      for (final e in kSearchEngines) (e.id, e.label),
                    ],
                    current: state.searchEngine,
                    onPick: (v) => unawaited(state.setSearchEngine(v)),
                  ),
                ),
                SettingRow(
                  title: state.t('defaultBrowser'),
                  icon: CupertinoIcons.compass_fill,
                  iconColor: NLColors.teal,
                  subtitle: _isDefault == true
                      ? state.t('isDefault')
                      : state.t('setDefault'),
                  onTap: _isDefault == true
                      ? null
                      : () async {
                          try {
                            await state.engine.requestDefaultBrowser();
                          } catch (e) {
                            state.toast('$e');
                          }
                          await _refreshDefault();
                        },
                ),
              ],
            ),
            SectionTitle(state.t('appearance')),
            SettingGroup(
              children: [
                SettingRow(
                  title: state.t('themeMode'),
                  icon: CupertinoIcons.moon_fill,
                  iconColor: NLColors.indigo,
                  subtitle: switch (state.themeSetting) {
                    'light' => state.t('themeLight'),
                    'dark' => state.t('themeDark'),
                    _ => state.t('themeSystem'),
                  },
                  onTap: () => _choiceSheet(
                    title: state.t('themeMode'),
                    options: [
                      ('system', state.t('themeSystem')),
                      ('light', state.t('themeLight')),
                      ('dark', state.t('themeDark')),
                    ],
                    current: state.themeSetting,
                    onPick: (v) => unawaited(state.setThemeSetting(v)),
                  ),
                ),
                SettingRow(
                  title: state.t('wallpaper'),
                  subtitle: state.homeWallpaperPath == null
                      ? 'Netline'
                      : state.t('chooseWallpaper'),
                  icon: CupertinoIcons.photo_fill,
                  iconColor: NLColors.teal,
                  onTap: () => _wallpaperSheet(context),
                ),
                SettingRow(
                  title: state.t('glassBlur'),
                  subtitle: state.t('glassBlurHint'),
                  icon: CupertinoIcons.sparkles,
                  iconColor: NLColors.purple,
                  trailing: IOSSwitch(
                    value: state.glassBlur,
                    onChanged: (v) => unawaited(state.setGlassBlur(v)),
                  ),
                ),
              ],
            ),
            SectionTitle(state.t('privacy')),
            SettingGroup(
              children: [
                _privacyRow(
                  'doh',
                  state.t('doh'),
                  state.t('dohHint'),
                  CupertinoIcons.lock_shield_fill,
                  NLColors.green(context),
                ),
                _privacyRow(
                  'webrtc',
                  state.t('webrtc'),
                  state.t('webrtcHint'),
                  CupertinoIcons.video_camera_solid,
                  NLColors.teal,
                ),
                _privacyRow(
                  'resistFingerprint',
                  state.t('resistFingerprint'),
                  state.t('resistFingerprintHint'),
                  CupertinoIcons.hand_raised_fill,
                  NLColors.orange,
                ),
                _privacyRow(
                  'gpc',
                  state.t('gpc'),
                  state.t('gpcHint'),
                  CupertinoIcons.eye_slash_fill,
                  NLColors.purple,
                ),
                _privacyRow(
                  'httpsUpgrade',
                  state.t('httpsUpgrade'),
                  state.t('httpsUpgradeHint'),
                  CupertinoIcons.lock_fill,
                  NLColors.accent(context),
                ),
                _privacyRow(
                  'stripQuery',
                  state.t('stripQuery'),
                  state.t('stripQueryHint'),
                  CupertinoIcons.link,
                  NLColors.pink,
                ),
              ],
            ),
            V11SettingsSection(state: state),
            SectionTitle(state.t('data')),
            SettingGroup(
              children: [
                SettingRow(
                  title: state.t('importData'),
                  icon: CupertinoIcons.square_arrow_down_fill,
                  iconColor: NLColors.green(context),
                  onTap: () => _push(context, ImportDataScreen(state: state)),
                ),
                SettingRow(
                  title: state.t('offlinePages'),
                  subtitle: '${state.offlinePages.length}',
                  icon: CupertinoIcons.arrow_down_doc_fill,
                  iconColor: NLColors.orange,
                  onTap: () => _push(context, OfflinePagesScreen(state: state)),
                ),
                SettingRow(
                  title: state.t('sitePermissions'),
                  icon: CupertinoIcons.lock_shield_fill,
                  iconColor: NLColors.accent(context),
                  onTap: () =>
                      _push(context, SitePermissionsScreen(state: state)),
                ),
                SettingRow(
                  title: state.t('autofill'),
                  icon: CupertinoIcons.textbox,
                  iconColor: NLColors.teal,
                  onTap: () => _push(context, AutofillScreen(state: state)),
                ),
                SettingRow(
                  title: state.t('clearHistory'),
                  icon: CupertinoIcons.clock_fill,
                  iconColor: NLColors.teal,
                  onTap: () async {
                    final ok = await _confirm(
                      context,
                      state.t('clearHistory'),
                      state.t('confirmClearAll'),
                    );
                    if (ok) state.clearHistory();
                  },
                ),
                SettingRow(
                  title: state.t('clearAllData'),
                  icon: CupertinoIcons.trash_fill,
                  iconColor: NLColors.red(context),
                  destructive: true,
                  onTap: () async {
                    final ok = await _confirm(
                      context,
                      state.t('clearAllData'),
                      state.t('confirmClearAll'),
                    );
                    if (!ok) return;
                    try {
                      await state.engine.clearAllData();
                      state.toast(state.t('allDataCleared'));
                    } catch (e) {
                      state.toast('$e');
                    }
                  },
                ),
              ],
            ),
            SectionTitle(state.t('updates')),
            SettingGroup(
              children: [
                SettingRow(
                  title: _checkingUpdate
                      ? state.t('checkingUpdate')
                      : state.t('checkUpdate'),
                  subtitle: _updateStatus,
                  icon: CupertinoIcons.arrow_down_circle_fill,
                  iconColor: NLColors.green(context),
                  trailing: _checkingUpdate
                      ? const CupertinoActivityIndicator()
                      : null,
                  onTap: _checkingUpdate ? null : _checkUpdate,
                ),
                if (_availableVersion != null)
                  SettingRow(
                    title: '${state.t('updateNow')} · $_availableVersion',
                    icon: CupertinoIcons.bolt_fill,
                    iconColor: NLColors.orange,
                    onTap: _applyUpdate,
                  ),
                if (_availableVersion != null)
                  SettingRow(
                    title: state.t('updateFullApk'),
                    icon: CupertinoIcons.arrow_down_doc_fill,
                    iconColor: NLColors.teal,
                    onTap: _openFullApk,
                  ),
              ],
            ),
            SectionTitle(state.t('about')),
            GlassCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    state.t('aboutText'),
                    style: const TextStyle(fontSize: 15, height: 1.45),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    '${state.t('currentVersion')} $kAppVersion'
                    '${state.engineVersion.isEmpty ? '' : ' · ${state.t('engineVersion')} ${state.engineVersion}'}',
                    style: TextStyle(
                      color: NLColors.secondaryLabel(context),
                      fontSize: 13,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    '${state.blockedTotal} ${state.t('blockedTotal')}',
                    style: TextStyle(
                      color: NLColors.secondaryLabel(context),
                      fontSize: 13,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _privacyRow(
    String key,
    String title,
    String hint,
    IconData icon,
    Color color,
  ) {
    return SettingRow(
      title: title,
      subtitle: hint,
      icon: icon,
      iconColor: color,
      trailing: IOSSwitch(
        value: state.privacy[key] ?? false,
        onChanged: (v) => unawaited(state.setPrivacy(key, v)),
      ),
    );
  }

  void _wallpaperSheet(BuildContext context) {
    showGlassSheet<void>(
      context,
      (sheet) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            state.t('wallpaper'),
            style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 12),
          SettingRow(
            title: state.t('chooseWallpaper'),
            icon: CupertinoIcons.photo_on_rectangle,
            iconColor: NLColors.teal,
            onTap: () async {
              Navigator.of(sheet).pop();
              try {
                final path = await state.engine.pickFile(mime: 'image/*');
                if (path != null && path.isNotEmpty) {
                  await state.setHomeWallpaper(path);
                  state.toast(state.t('wallpaperSet'));
                }
              } catch (e) {
                state.toast('$e');
              }
            },
          ),
          for (var i = 0; i < BrowserState.wallpaperCount; i++)
            SettingRow(
              title: '${state.t('wallpaper')} ${i + 1}',
              icon: CupertinoIcons.photo_fill,
              iconColor: wallpaperPalettes[i][2],
              trailing: state.wallpaperMode == 'fixed' &&
                      state.wallpaperIndex == i &&
                      state.homeWallpaperPath == null
                  ? Icon(CupertinoIcons.checkmark_circle_fill,
                      color: NLColors.accent(sheet))
                  : null,
              onTap: () async {
                Navigator.of(sheet).pop();
                await state.setWallpaperChoice('fixed', i);
                state.toast(state.t('wallpaperSet'));
              },
            ),
          SettingRow(
            title: state.t('wallpaperAutoLaunch'),
            icon: CupertinoIcons.shuffle,
            iconColor: NLColors.teal,
            trailing: state.wallpaperMode == 'autoLaunch'
                ? Icon(CupertinoIcons.checkmark_circle_fill,
                    color: NLColors.accent(sheet))
                : null,
            onTap: () async {
              Navigator.of(sheet).pop();
              await state.setWallpaperChoice(
                  'autoLaunch', state.wallpaperIndex);
              state.toast(state.t('wallpaperSet'));
            },
          ),
          SettingRow(
            title: state.t('wallpaperDaily'),
            icon: CupertinoIcons.calendar,
            iconColor: NLColors.orange,
            trailing: state.wallpaperMode == 'daily'
                ? Icon(CupertinoIcons.checkmark_circle_fill,
                    color: NLColors.accent(sheet))
                : null,
            onTap: () async {
              Navigator.of(sheet).pop();
              await state.setWallpaperChoice('daily', state.wallpaperIndex);
              state.toast(state.t('wallpaperSet'));
            },
          ),
          SettingRow(
            title: state.t('resetWallpaper'),
            icon: CupertinoIcons.arrow_counterclockwise,
            iconColor: NLColors.orange,
            onTap: () async {
              Navigator.of(sheet).pop();
              await state.setHomeWallpaper(null);
              state.toast(state.t('wallpaperSet'));
            },
          ),
        ],
      ),
    );
  }

  void _choiceSheet({
    required String title,
    required List<(String, String)> options,
    required String current,
    required ValueChanged<String> onPick,
  }) {
    showGlassSheet<void>(
      context,
      (sheet) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            title,
            style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 12),
          for (final (value, label) in options)
            SettingRow(
              title: label,
              trailing: value == current
                  ? Icon(
                      CupertinoIcons.checkmark,
                      color: NLColors.accent(sheet),
                    )
                  : null,
              onTap: () {
                onPick(value);
                Navigator.of(sheet).pop();
              },
            ),
        ],
      ),
    );
  }

  // ------------------------------------------------------------- delta update
  // Real ApkDiffPatch flow (Toolbox pattern): fetch update.json, compare
  // versionCode with the installed APK, download the small patch when one
  // matches the installed build, verify hashes, reconstruct byte-for-byte
  // natively (package/version/certificate checked there), then install.
  // Any mismatch or failure falls back to the full APK.
  static const MethodChannel _deltaChannel = MethodChannel(
    'com.ahmed.netline/delta_update',
  );
  Map<String, dynamic>? _manifest;

  Future<void> _checkUpdate() async {
    setState(() {
      _checkingUpdate = true;
      _updateStatus = null;
      _availableVersion = null;
    });
    try {
      final client = HttpClient()
        ..connectionTimeout = const Duration(seconds: 15);
      final request = await client.getUrl(Uri.parse(kUpdateManifestUrl));
      final response = await request.close();
      final body = await response.transform(utf8.decoder).join();
      client.close();
      final manifest = jsonDecode(body) as Map<String, dynamic>;
      _manifest = manifest;
      final version = manifest['version']?.toString() ?? '';
      _fullApkUrl =
          (manifest['fullApkUrl'] ?? manifest['apkUrl'] ?? manifest['url'])
              ?.toString();
      var newer = version.isNotEmpty && _isNewer(version, kAppVersion);
      try {
        final info = await _deltaChannel.invokeMapMethod<String, dynamic>(
          'getInstalledInfo',
        );
        final installedCode = (info?['versionCode'] as num?)?.toInt() ?? 0;
        final manifestCode = (manifest['versionCode'] as num?)?.toInt() ?? 0;
        if (manifestCode > 0) newer = manifestCode > installedCode;
      } catch (_) {
        // Version-name comparison above still stands.
      }
      if (!mounted) return;
      setState(() {
        _checkingUpdate = false;
        if (newer) {
          _availableVersion = version;
          _updateStatus = '${state.t('updateAvailable')}: $version';
        } else {
          _updateStatus = state.t('upToDate');
        }
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _checkingUpdate = false;
        _updateStatus = state.t('updateCheckFailed');
      });
    }
  }

  bool _isNewer(String candidate, String current) {
    List<int> parts(String v) => v
        .split('+')
        .first
        .split('.')
        .map((p) => int.tryParse(p.replaceAll(RegExp(r'[^0-9]'), '')) ?? 0)
        .toList();
    final a = parts(candidate);
    final b = parts(current);
    for (var i = 0; i < 3; i++) {
      final x = i < a.length ? a[i] : 0;
      final y = i < b.length ? b[i] : 0;
      if (x != y) return x > y;
    }
    return false;
  }

  Future<File> _downloadToCache(String url, String name) async {
    final dir = Directory('${Directory.systemTemp.path}/netline-update')
      ..createSync(recursive: true);
    final file = File('${dir.path}/$name');
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 20);
    final request = await client.getUrl(Uri.parse(url));
    final response = await request.close();
    if (response.statusCode != 200) {
      client.close();
      throw HttpException('HTTP ${response.statusCode}');
    }
    await response.pipe(file.openWrite());
    client.close();
    return file;
  }

  Future<void> _applyUpdate() async {
    final manifest = _manifest;
    if (manifest == null) {
      await _checkUpdate();
      return;
    }
    setState(() => _updateStatus = state.t('pl_downloading'));
    try {
      final canInstall =
          await _deltaChannel.invokeMethod<bool>('canInstall') ?? false;
      if (!canInstall) {
        await _deltaChannel.invokeMethod('openInstallSettings');
        if (mounted) {
          setState(() => _updateStatus = state.t('updateCheckFailed'));
        }
        return;
      }
      final patchUrl = manifest['patchUrl']?.toString();
      final patchSha = manifest['patchSha256']?.toString();
      final apkSha = (manifest['apkSha256'] ?? manifest['sha256'])?.toString();
      var installed = false;
      if (patchUrl != null && patchSha != null && apkSha != null) {
        try {
          final patch = await _downloadToCache(patchUrl, 'update.patch');
          final patchOk = await _deltaChannel.invokeMethod<bool>(
            'verifyFileSha256',
            {'path': patch.path, 'expectedSha256': patchSha},
          );
          if (patchOk == true) {
            final rebuilt = await _deltaChannel
                .invokeMapMethod<String, dynamic>('applyPatch', {
                  'patchPath': patch.path,
                  'expectedApkSha256': apkSha,
                });
            final apkPath = rebuilt?['apkPath']?.toString();
            if (apkPath != null) {
              await _deltaChannel.invokeMethod('installApk', {'path': apkPath});
              installed = true;
            }
          }
        } catch (_) {
          installed = false; // fall through to full APK
        }
      }
      if (!installed) {
        final url = _fullApkUrl;
        if (url == null) throw StateError('no full APK URL in manifest');
        final apk = await _downloadToCache(url, 'Netline-update.apk');
        if (apkSha != null) {
          final ok = await _deltaChannel.invokeMethod<bool>(
            'verifyFileSha256',
            {'path': apk.path, 'expectedSha256': apkSha},
          );
          if (ok != true) throw StateError('full APK hash mismatch');
        }
        await _deltaChannel.invokeMethod('installApk', {'path': apk.path});
      }
      if (mounted) setState(() => _updateStatus = null);
    } catch (e) {
      if (mounted) {
        setState(() => _updateStatus = state.t('updateCheckFailed'));
      }
      await _openFullApk();
    }
  }

  Future<void> _openFullApk() async {
    final url =
        _fullApkUrl ?? 'https://github.com/veyrion-dev/Netline/releases/latest';
    try {
      await state.engine.openExternal(url);
    } catch (e) {
      state.toast('$e');
    }
  }
}
