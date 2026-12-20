import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';

/// iOS structural-glass theme (PERMANENT-THEME.md):
/// glass only on the floating control layer, glow background behind it,
/// frosted cards, spring motion everywhere, no ripple, no FAB, no drawer.

class NLColors {
  NLColors._();

  static const Color blueLight = Color(0xFF0E7C86); // Netline teal (falcon wing)
  static const Color blueDark = Color(0xFF1FB6C1); // Netline teal, dark mode
  static const Color greenLight = Color(0xFF34C759);
  static const Color greenDark = Color(0xFF30D158);
  static const Color redLight = Color(0xFFFF3B30);
  static const Color redDark = Color(0xFFFF453A);
  static const Color orange = Color(0xFFD9A441); // Netline gold (falcon)
  static const Color purple = Color(0xFFAF52DE);
  static const Color teal = Color(0xFF1FB6C1);
  static const Color pink = Color(0xFFFF2D55);
  static const Color indigo = Color(0xFF5856D6);

  static bool isDark(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark;

  static Color accent(BuildContext c) => isDark(c) ? blueDark : blueLight;
  static Color green(BuildContext c) => isDark(c) ? greenDark : greenLight;
  static Color red(BuildContext c) => isDark(c) ? redDark : redLight;
  static Color background(BuildContext c) =>
      isDark(c) ? const Color(0xFF060D24) : const Color(0xFFF2F2F7); // deep navy
  static Color card(BuildContext c) =>
      isDark(c) ? const Color(0xFF1C1C1E) : Colors.white;
  static Color label(BuildContext c) => isDark(c) ? Colors.white : Colors.black;
  static Color secondaryLabel(BuildContext c) =>
      isDark(c) ? const Color(0xFFB9B9C0) : const Color(0xFF6C6C70);
  static Color separator(BuildContext c) =>
      isDark(c) ? const Color(0xFF38383A) : const Color(0xFFD1D1D6);
  static Color fieldFill(BuildContext c) =>
      isDark(c) ? const Color(0xFF2C2C2E) : const Color(0xFFE9E9EB);

  /// Distinct container palette (also used for feature tiles).
  static const List<Color> palette = [
    blueLight,
    greenLight,
    orange,
    purple,
    pink,
    teal,
    indigo,
    redLight,
  ];

  static ThemeData build(Brightness brightness, String lang) {
    final dark = brightness == Brightness.dark;
    final font = lang == 'ar' ? 'Tajawal' : 'Inter';
    final accent = dark ? blueDark : blueLight;
    final base = ThemeData(
      brightness: brightness,
      useMaterial3: true,
      fontFamily: font,
      fontFamilyFallback: const ['Tajawal', 'Inter'],
      scaffoldBackgroundColor: dark ? Colors.black : const Color(0xFFF2F2F7),
      colorScheme:
          ColorScheme.fromSeed(
            seedColor: accent,
            brightness: brightness,
          ).copyWith(
            primary: accent,
            surface: dark ? const Color(0xFF1C1C1E) : Colors.white,
            error: dark ? redDark : redLight,
          ),
      splashFactory: NoSplash.splashFactory,
      highlightColor: Colors.transparent,
    );
    return base.copyWith(
      textTheme: base.textTheme.apply(
        fontFamily: font,
        fontFamilyFallback: const ['Tajawal', 'Inter'],
        bodyColor: dark ? Colors.white : Colors.black,
        displayColor: dark ? Colors.white : Colors.black,
        decoration: TextDecoration.none,
      ),
      iconTheme: IconThemeData(color: dark ? Colors.white : Colors.black),
    );
  }
}

/// Spring curves: sheet damping .8/response .3, move 1.0/.4 (theme doc).
class NLSpring {
  NLSpring._();
  static const Curve sheet = Cubic(0.32, 0.72, 0, 1);
  static const Curve move = Cubic(0.25, 1.0, 0.35, 1.0);

  /// Slight overshoot for indicator / pop motions.
  static const Curve pop = Cubic(0.34, 1.45, 0.64, 1);
  static const Duration fast = Duration(milliseconds: 280);
  static const Duration normal = Duration(milliseconds: 300);
}

/// Whether glass blur is enabled (settings toggle `state.glassBlur`).
/// When off, glass surfaces become near-opaque with the same hairline border.
class GlassBlurScope extends InheritedWidget {
  const GlassBlurScope({
    super.key,
    required this.enabled,
    required super.child,
  });
  final bool enabled;

  static bool of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<GlassBlurScope>()?.enabled ??
      true;

  @override
  bool updateShouldNotify(GlassBlurScope old) => old.enabled != enabled;
}

/// Colored glow/gradient backdrop that the glass layer floats over.
class GlowBackground extends StatelessWidget {
  const GlowBackground({super.key, required this.child, this.private = false});
  final Widget child;
  final bool private;

  @override
  Widget build(BuildContext context) {
    final dark = NLColors.isDark(context) || private;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: private
            ? const Color(0xFF120A24)
            : (dark ? Colors.black : const Color(0xFFF2F2F7)),
      ),
      child: Stack(
        fit: StackFit.expand,
        children: [
          PositionedDirectional(
            top: -120,
            start: -80,
            child: _glow(
              (private ? NLColors.purple : NLColors.accent(context)).withValues(
                alpha: dark ? 0.32 : 0.20,
              ),
              320,
            ),
          ),
          PositionedDirectional(
            top: 160,
            end: -120,
            child: _glow(
              (private ? NLColors.indigo : NLColors.teal).withValues(
                alpha: dark ? 0.24 : 0.16,
              ),
              300,
            ),
          ),
          PositionedDirectional(
            bottom: -140,
            start: 40,
            child: _glow(
              NLColors.pink.withValues(alpha: dark ? 0.14 : 0.10),
              280,
            ),
          ),
          child,
        ],
      ),
    );
  }

  Widget _glow(Color color, double size) => IgnorePointer(
    child: Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: RadialGradient(colors: [color, color.withValues(alpha: 0)]),
      ),
    ),
  );
}

/// Frosted glass surface: BackdropFilter sigma ~10 + tint + hairline border
/// + top highlight; opaque fallback when blur is disabled.
class GlassSurface extends StatelessWidget {
  const GlassSurface({
    super.key,
    required this.child,
    this.radius = 20,
    this.padding,
    this.tintAlpha,
    this.frosted = false,
  });

  final Widget child;
  final double radius;
  final EdgeInsetsGeometry? padding;
  final double? tintAlpha;

  /// Backdrop blur is expensive on mid-range GPUs; only floating chrome
  /// (bottom bar, sheets) opts in. List cards use a near-opaque surface.
  final bool frosted;

  @override
  Widget build(BuildContext context) {
    final dark = NLColors.isDark(context);
    final blur = frosted && GlassBlurScope.of(context);
    final tint = (dark ? const Color(0xFF1C1C1E) : Colors.white).withValues(
      alpha: tintAlpha ?? (blur ? (dark ? 0.55 : 0.68) : (dark ? 0.92 : 0.97)),
    );
    final content = Container(
      padding: padding,
      decoration: BoxDecoration(
        color: tint,
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(
          color: Colors.white.withValues(alpha: dark ? 0.14 : 0.45),
          width: 0.7,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: dark ? 0.35 : 0.10),
            blurRadius: 24,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: child,
    );
    final clipped = ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: blur
          ? BackdropFilter(
              filter: ImageFilter.blur(sigmaX: 6, sigmaY: 6),
              child: content,
            )
          : content,
    );
    return RepaintBoundary(child: clipped);
  }
}

/// Frosted content card (radius 16–20). Optionally pressable.
class GlassCard extends StatelessWidget {
  const GlassCard({
    super.key,
    required this.child,
    this.onTap,
    this.onLongPress,
    this.padding = const EdgeInsets.all(16),
    this.radius = 20,
  });

  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final EdgeInsetsGeometry padding;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final card = GlassSurface(radius: radius, padding: padding, child: child);
    if (onTap == null && onLongPress == null) return card;
    return Pressable(onTap: onTap, onLongPress: onLongPress, child: card);
  }
}

/// Floating glass bar (bottom address/tab bar, capsule radius 28).
class GlassBar extends StatelessWidget {
  const GlassBar({super.key, required this.child, this.padding});
  final Widget child;
  final EdgeInsetsGeometry? padding;

  @override
  Widget build(BuildContext context) => GlassSurface(
    frosted: true,
    radius: 28,
    padding: padding ?? const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
    child: child,
  );
}

/// Press feedback: spring scale to 0.97 + slight dim, no ripple.
class Pressable extends StatefulWidget {
  const Pressable({
    super.key,
    required this.child,
    this.onTap,
    this.onLongPress,
  });

  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;

  @override
  State<Pressable> createState() => _PressableState();
}

class _PressableState extends State<Pressable>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    value: 1,
    lowerBound: 0.9,
    upperBound: 1.05,
  );

  void _springTo(double target) {
    _c.animateWith(
      SpringSimulation(
        const SpringDescription(mass: 1, stiffness: 420, damping: 26),
        _c.value,
        target,
        0,
      ),
    );
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onTap != null || widget.onLongPress != null;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: widget.onTap,
      onLongPress: widget.onLongPress,
      onTapDown: enabled ? (_) => _springTo(0.97) : null,
      onTapUp: enabled ? (_) => _springTo(1) : null,
      onTapCancel: enabled ? () => _springTo(1) : null,
      child: AnimatedBuilder(
        animation: _c,
        builder: (_, child) => Transform.scale(
          scale: _c.value,
          child: Opacity(
            opacity: 1 - (1 - _c.value).clamp(0, 0.03) * 4,
            child: child,
          ),
        ),
        child: widget.child,
      ),
    );
  }
}

/// Staggered spring entrance for cards/lists (fade + rise, index-delayed).
class StaggerIn extends StatefulWidget {
  const StaggerIn({super.key, required this.index, required this.child});
  final int index;
  final Widget child;

  @override
  State<StaggerIn> createState() => _StaggerInState();
}

class _StaggerInState extends State<StaggerIn>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: NLSpring.normal,
  );

  @override
  void initState() {
    super.initState();
    Future<void>.delayed(
      Duration(milliseconds: math.min(widget.index, 10) * 45),
      () {
        if (mounted) _c.forward();
      },
    );
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final anim = CurvedAnimation(parent: _c, curve: NLSpring.pop);
    return AnimatedBuilder(
      animation: anim,
      builder: (_, child) => Opacity(
        opacity: anim.value.clamp(0, 1),
        child: Transform.translate(
          offset: Offset(0, 18 * (1 - anim.value)),
          child: child,
        ),
      ),
      child: widget.child,
    );
  }
}

/// Spring page transition: slide + fade + subtle scale, sheet curve.
class SpringPage<T> extends PageRouteBuilder<T> {
  SpringPage({required WidgetBuilder builder, super.settings})
    : super(
        transitionDuration: NLSpring.normal,
        reverseTransitionDuration: NLSpring.fast,
        pageBuilder: (context, _, _) => builder(context),
        transitionsBuilder: (context, animation, _, child) {
          final curved = CurvedAnimation(
            parent: animation,
            curve: NLSpring.sheet,
          );
          final rtl = Directionality.of(context) == TextDirection.rtl;
          return FadeTransition(
            opacity: curved,
            child: SlideTransition(
              position: Tween<Offset>(
                begin: Offset(rtl ? -0.06 : 0.06, 0.03),
                end: Offset.zero,
              ).animate(curved),
              child: ScaleTransition(
                scale: Tween<double>(begin: 0.985, end: 1).animate(curved),
                child: child,
              ),
            ),
          );
        },
      );
}

/// Spring bottom sheet (glass, radius 20 top).
Future<T?> showGlassSheet<T>(BuildContext context, WidgetBuilder builder) {
  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    barrierColor: Colors.black.withValues(alpha: 0.35),
    builder: (context) => Padding(
      padding: EdgeInsets.only(
        left: 12,
        right: 12,
        bottom: MediaQuery.viewInsetsOf(context).bottom + 12,
      ),
      child: GlassSurface(
        frosted: true,
        radius: 24,
        tintAlpha: GlassBlurScope.of(context) ? 0.82 : 0.98,
        child: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 38,
                  height: 5,
                  margin: const EdgeInsets.only(bottom: 14),
                  decoration: BoxDecoration(
                    color: NLColors.secondaryLabel(context)
                        .withValues(alpha: 0.5),
                    borderRadius: BorderRadius.circular(3),
                  ),
                ),
                Flexible(child: builder(context)),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

class SectionTitle extends StatelessWidget {
  const SectionTitle(this.text, {super.key, this.trailing});
  final String text;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(4, 20, 4, 10),
    child: Row(
      children: [
        Expanded(
          child: Text(
            text,
            style: TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.w700,
              color: NLColors.accent(context),
              decoration: TextDecoration.none,
            ),
          ),
        ),
        ?trailing,
      ],
    ),
  );
}

/// iOS grouped-list row: icon tile, title/subtitle, trailing control.
class SettingRow extends StatelessWidget {
  const SettingRow({
    super.key,
    required this.title,
    this.subtitle,
    this.icon,
    this.iconColor,
    this.trailing,
    this.onTap,
    this.destructive = false,
  });

  final String title;
  final String? subtitle;
  final IconData? icon;
  final Color? iconColor;
  final Widget? trailing;
  final VoidCallback? onTap;
  final bool destructive;

  @override
  Widget build(BuildContext context) {
    final row = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      child: Row(
        children: [
          if (icon != null) ...[
            Container(
              width: 32,
              height: 32,
              decoration: BoxDecoration(
                color: iconColor ?? NLColors.accent(context),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Icon(icon, size: 19, color: Colors.white),
            ),
            const SizedBox(width: 12),
          ],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    fontSize: 16,
                    color: destructive
                        ? NLColors.red(context)
                        : NLColors.label(context),
                  ),
                ),
                if (subtitle != null)
                  Text(
                    subtitle!,
                    style: TextStyle(
                      fontSize: 13,
                      color: NLColors.secondaryLabel(context),
                    ),
                  ),
              ],
            ),
          ),
          ?trailing,
          if (onTap != null && trailing == null)
            Icon(
              Directionality.of(context) == TextDirection.rtl
                  ? CupertinoIcons.chevron_left
                  : CupertinoIcons.chevron_right,
              size: 18,
              color: NLColors.secondaryLabel(context),
            ),
        ],
      ),
    );
    if (onTap == null) return row;
    return Pressable(onTap: onTap, child: row);
  }
}

/// Grouped settings card containing [SettingRow]s with hairline separators.
class SettingGroup extends StatelessWidget {
  const SettingGroup({super.key, required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final rows = <Widget>[];
    for (var i = 0; i < children.length; i++) {
      if (i > 0) {
        rows.add(
          Divider(
            height: 0.6,
            thickness: 0.6,
            indent: 58,
            color: NLColors.separator(context).withValues(alpha: 0.6),
          ),
        );
      }
      rows.add(children[i]);
    }
    return GlassCard(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Column(children: rows),
    );
  }
}

/// iOS switch (Cupertino), accent when on.
class IOSSwitch extends StatelessWidget {
  const IOSSwitch({super.key, required this.value, required this.onChanged});
  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) => CupertinoSwitch(
    value: value,
    onChanged: onChanged,
    activeTrackColor: NLColors.green(context),
  );
}

/// Floating bottom tab bar (≤5 destinations) with a spring-sliding indicator.
class FloatingTabBar extends StatelessWidget {
  const FloatingTabBar({
    super.key,
    required this.index,
    required this.onChanged,
    required this.items,
  });

  final int index;
  final ValueChanged<int> onChanged;
  final List<({IconData icon, String label})> items;

  @override
  Widget build(BuildContext context) {
    final rtl = Directionality.of(context) == TextDirection.rtl;
    return GlassBar(
      padding: const EdgeInsets.all(5),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final slot = constraints.maxWidth / items.length;
          final indicatorStart = rtl
              ? constraints.maxWidth - slot * (index + 1)
              : slot * index;
          return SizedBox(
            height: 56,
            child: Stack(
              children: [
                AnimatedPositioned(
                  duration: NLSpring.normal,
                  curve: NLSpring.pop,
                  left: indicatorStart,
                  top: 0,
                  bottom: 0,
                  width: slot,
                  child: Container(
                    decoration: BoxDecoration(
                      color: NLColors.accent(context).withValues(alpha: 0.16),
                      borderRadius: BorderRadius.circular(24),
                    ),
                  ),
                ),
                Row(
                  children: [
                    for (var i = 0; i < items.length; i++)
                      Expanded(
                        child: Pressable(
                          onTap: () => onChanged(i),
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Icon(
                                items[i].icon,
                                size: 24,
                                color: i == index
                                    ? NLColors.accent(context)
                                    : NLColors.secondaryLabel(context),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                items[i].label,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: i == index
                                      ? FontWeight.w600
                                      : FontWeight.w400,
                                  color: i == index
                                      ? NLColors.accent(context)
                                      : NLColors.secondaryLabel(context),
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
          );
        },
      ),
    );
  }
}

/// Bouncing scroll physics used everywhere (iOS rubber-band).
const ScrollPhysics nlPhysics = BouncingScrollPhysics(
  parent: AlwaysScrollableScrollPhysics(),
);
