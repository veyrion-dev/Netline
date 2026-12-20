/// Shared helpers for Netline feature screens (agent C).
/// Talks to agent B's contract (BrowserState / Engine / Store / L) exactly as
/// named in SPEC.md. Engine calls try positional then named arguments so the
/// screens survive either Dart signature B chose for the same method names.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../i18n.dart';
import '../state.dart';
import 'feature_strings.dart';
import 'logic.dart';

/// Translate [key]: B's L.t first, featureStrings as fallback.
String tr(BrowserState state, String key) {
  try {
    final v = L.t(key, state.lang);
    if (v.isNotEmpty && v != key) return v;
  } catch (_) {
    /* fall through */
  }
  final entry = featureStrings[key];
  if (entry == null) return key;
  return entry[state.lang] ?? entry['en'] ?? key;
}

// ------------------------------------------------------------ engine calls -
Future<dynamic> _call(
  BrowserState s,
  String name,
  List<dynamic> pos,
  Map<Symbol, dynamic> named,
) async {
  final dynamic e = s.engine;
  try {
    return await _dispatch(e, name, pos, null);
  } on NoSuchMethodError {
    return await _dispatch(e, name, const [], named);
  }
}

Future<dynamic> _dispatch(
  dynamic e,
  String name,
  List<dynamic> pos,
  Map<Symbol, dynamic>? named,
) {
  // Dynamic dispatch by name; named==null means positional form.
  final Map<Symbol, dynamic> n = named ?? const {};
  switch (name) {
    case 'evalActive':
      return named == null
          ? e.evalActive(pos[0])
          : e.evalActive(code: n[#code]);
    case 'shieldCommand':
      return named == null
          ? e.shieldCommand(pos[0], pos[1])
          : e.shieldCommand(command: n[#command], args: n[#args]);
    case 'keystoreEncrypt':
      return named == null
          ? e.keystoreEncrypt(pos[0])
          : e.keystoreEncrypt(plain: n[#plain]);
    case 'keystoreDecrypt':
      return named == null
          ? e.keystoreDecrypt(pos[0])
          : e.keystoreDecrypt(cipher: n[#cipher]);
    case 'biometricAuth':
      return named == null
          ? e.biometricAuth(pos[0])
          : e.biometricAuth(title: n[#title]);
    case 'pickFile':
      return named == null ? e.pickFile(pos[0]) : e.pickFile(mime: n[#mime]);
    case 'saveToDownloads':
      return named == null
          ? e.saveToDownloads(pos[0], pos[1])
          : e.saveToDownloads(path: n[#path], filename: n[#filename]);
    case 'openExternal':
      return named == null
          ? e.openExternal(pos[0])
          : e.openExternal(url: n[#url]);
    case 'shareText':
      return named == null ? e.shareText(pos[0]) : e.shareText(text: n[#text]);
    case 'installAddon':
      return named == null
          ? e.installAddon(pos[0])
          : e.installAddon(url: n[#url]);
    case 'installAddonFile':
      return named == null
          ? e.installAddonFile(pos[0])
          : e.installAddonFile(path: n[#path]);
    case 'listAddons':
      return e.listAddons();
    case 'setAddonEnabled':
      return named == null
          ? e.setAddonEnabled(pos[0], pos[1])
          : e.setAddonEnabled(id: n[#id], enabled: n[#enabled]);
    case 'uninstallAddon':
      return named == null
          ? e.uninstallAddon(pos[0])
          : e.uninstallAddon(id: n[#id]);
    case 'startDownload':
      return named == null
          ? e.startDownload(pos[0], pos[1], pos[2])
          : e.startDownload(
              id: n[#id],
              url: n[#url],
              filename: n[#filename],
              cookie: n[#cookie],
              userAgent: n[#userAgent],
              referer: n[#referer],
            );
    case 'pauseDownload':
      return named == null
          ? e.pauseDownload(pos[0])
          : e.pauseDownload(id: n[#id]);
    case 'resumeDownload':
      return named == null
          ? e.resumeDownload(pos[0])
          : e.resumeDownload(id: n[#id]);
    case 'cancelDownload':
      return named == null
          ? e.cancelDownload(pos[0])
          : e.cancelDownload(id: n[#id]);
    case 'playMedia':
      return named == null
          ? e.playMedia(pos[0], pos[1], pos[2])
          : e.playMedia(n[#path], title: n[#title], isVideo: n[#isVideo]);
    case 'pauseMedia':
      return e.pauseMedia();
    case 'stopMedia':
      return e.stopMedia();
    case 'mediaState':
      return e.mediaState();
    default:
      throw StateError('unknown engine method $name');
  }
}

Future<String?> engineEval(BrowserState s, String code) async {
  final r = await _call(s, 'evalActive', [code], {#code: code});
  return r?.toString();
}

Future<dynamic> engineShield(
  BrowserState s,
  String command,
  Map<String, dynamic> args,
) => _call(
  s,
  'shieldCommand',
  [command, args],
  {#command: command, #args: args},
);

Future<String> engineEncrypt(BrowserState s, String plain) async =>
    (await _call(s, 'keystoreEncrypt', [plain], {#plain: plain})).toString();

Future<String> engineDecrypt(BrowserState s, String cipher) async =>
    (await _call(s, 'keystoreDecrypt', [cipher], {#cipher: cipher})).toString();

Future<bool> engineBiometric(BrowserState s, String title) async =>
    (await _call(s, 'biometricAuth', [title], {#title: title})) == true;

Future<String?> enginePickFile(BrowserState s, String mime) async {
  final r = await _call(s, 'pickFile', [mime], {#mime: mime});
  return r?.toString();
}

Future<String?> engineSaveToDownloads(
  BrowserState s,
  String path,
  String filename,
) async {
  final r = await _call(
    s,
    'saveToDownloads',
    [path, filename],
    {#path: path, #filename: filename},
  );
  return r?.toString();
}

Future<void> engineOpenExternal(BrowserState s, String url) async =>
    _call(s, 'openExternal', [url], {#url: url});

Future<dynamic> engineCall(
  BrowserState s,
  String name,
  List<dynamic> pos,
  Map<Symbol, dynamic> named,
) => _call(s, name, pos, named);

/// Engine event stream (Map events with `type`), empty if unavailable.
Stream<Map<dynamic, dynamic>> engineEvents(BrowserState s) {
  try {
    final dynamic stream = (s.engine as dynamic).events;
    if (stream is Stream) {
      return stream.map((e) => e is Map ? e : <dynamic, dynamic>{});
    }
  } catch (_) {
    /* no events */
  }
  return const Stream.empty();
}

// ------------------------------------------------------------------- store -
Future<String?> storeGet(BrowserState s, String key) async {
  final dynamic v = await (s.store as dynamic).getString(key);
  return v?.toString();
}

Future<void> storeSet(BrowserState s, String key, String value) async {
  await (s.store as dynamic).setString(key, value);
}

/// JSON list stored under [key] (plain, non-sensitive settings only).
Future<List<Map<String, dynamic>>> storeGetJsonList(
  BrowserState s,
  String key,
) async {
  final raw = await storeGet(s, key);
  if (raw == null || raw.isEmpty) return [];
  try {
    final decoded = jsonDecode(raw);
    if (decoded is List) {
      return decoded
          .whereType<Map>()
          .map((m) => m.map((k, v) => MapEntry(k.toString(), v)))
          .toList();
    }
  } catch (_) {
    /* corrupted -> empty */
  }
  return [];
}

Future<void> storeSetJsonList(
  BrowserState s,
  String key,
  List<Map<String, dynamic>> value,
) => storeSet(s, key, jsonEncode(value));

/// Sensitive JSON list: encrypted with the Android Keystore before storing.
Future<List<Map<String, dynamic>>> storeGetSecretList(
  BrowserState s,
  String key,
) async {
  final cipher = await storeGet(s, key);
  if (cipher == null || cipher.isEmpty) return [];
  final plain = await engineDecrypt(s, cipher);
  final decoded = jsonDecode(plain);
  if (decoded is List) {
    return decoded
        .whereType<Map>()
        .map((m) => m.map((k, v) => MapEntry(k.toString(), v)))
        .toList();
  }
  return [];
}

Future<void> storeSetSecretList(
  BrowserState s,
  String key,
  List<Map<String, dynamic>> value,
) async {
  final cipher = await engineEncrypt(s, jsonEncode(value));
  await storeSet(s, key, cipher);
}

Future<String?> storeGetSecret(BrowserState s, String key) async {
  final cipher = await storeGet(s, key);
  if (cipher == null || cipher.isEmpty) return null;
  return engineDecrypt(s, cipher);
}

Future<void> storeSetSecret(BrowserState s, String key, String value) async {
  await storeSet(s, key, await engineEncrypt(s, value));
}

// -------------------------------------------------------------------- http -
class HttpResult {
  HttpResult(this.status, this.body, this.headers);
  final int status;
  final String body;
  final Map<String, String> headers;
  dynamic get json {
    try {
      return jsonDecode(body);
    } catch (_) {
      return null;
    }
  }
}

/// Minimal JSON HTTP client (dart:io — no extra package in pubspec).
/// Retries 429 / 5xx with exponential backoff (honors Retry-After).
Future<HttpResult> httpJson(
  String method,
  String url, {
  Map<String, dynamic>? body,
  Map<String, String>? headers,
  int maxRetries = 4,
  Duration timeout = const Duration(seconds: 25),
  void Function(Duration wait)? onRateLimited,
}) async {
  var attempt = 0;
  while (true) {
    HttpResult result;
    try {
      result = await _httpOnce(method, url, body, headers, timeout);
    } on SocketException {
      if (attempt >= maxRetries) rethrow;
      await Future<void>.delayed(backoffDelay(attempt));
      attempt++;
      continue;
    }
    if ((result.status == 429 || result.status >= 500) &&
        attempt < maxRetries) {
      final retryAfter = int.tryParse(result.headers['retry-after'] ?? '');
      final wait = backoffDelay(attempt, retryAfterSeconds: retryAfter);
      onRateLimited?.call(wait);
      await Future<void>.delayed(wait);
      attempt++;
      continue;
    }
    return result;
  }
}

Future<HttpResult> _httpOnce(
  String method,
  String url,
  Map<String, dynamic>? body,
  Map<String, String>? headers,
  Duration timeout,
) async {
  final client = HttpClient()..connectionTimeout = timeout;
  try {
    final req = await client.openUrl(method, Uri.parse(url)).timeout(timeout);
    req.headers.set(HttpHeaders.acceptHeader, 'application/json');
    req.headers.set(HttpHeaders.userAgentHeader, 'Netline/1.1');
    headers?.forEach((k, v) => req.headers.set(k, v));
    if (body != null) {
      req.headers.contentType = ContentType.json;
      req.write(jsonEncode(body));
    }
    final resp = await req.close().timeout(timeout);
    final text = await resp.transform(utf8.decoder).join().timeout(timeout);
    final hdrs = <String, String>{};
    resp.headers.forEach(
      (k, values) => hdrs[k.toLowerCase()] = values.join(','),
    );
    return HttpResult(resp.statusCode, text, hdrs);
  } finally {
    client.close(force: true);
  }
}

/// Plain-text GET (RSS feeds, WebDAV download).
Future<HttpResult> httpText(
  String url, {
  Map<String, String>? headers,
  Duration timeout = const Duration(seconds: 25),
}) async {
  final client = HttpClient()..connectionTimeout = timeout;
  try {
    final req = await client.getUrl(Uri.parse(url)).timeout(timeout);
    req.headers.set(HttpHeaders.userAgentHeader, 'Netline/1.1');
    headers?.forEach((k, v) => req.headers.set(k, v));
    final resp = await req.close().timeout(timeout);
    final text = await resp.transform(utf8.decoder).join().timeout(timeout);
    final hdrs = <String, String>{};
    resp.headers.forEach(
      (k, values) => hdrs[k.toLowerCase()] = values.join(','),
    );
    return HttpResult(resp.statusCode, text, hdrs);
  } finally {
    client.close(force: true);
  }
}

/// Raw PUT (WebDAV upload of the encrypted package).
Future<HttpResult> httpPutText(
  String url,
  String body, {
  Map<String, String>? headers,
}) async {
  final client = HttpClient();
  try {
    final req = await client.putUrl(Uri.parse(url));
    req.headers.set(HttpHeaders.userAgentHeader, 'Netline/1.1');
    headers?.forEach((k, v) => req.headers.set(k, v));
    req.write(body);
    final resp = await req.close();
    final text = await resp.transform(utf8.decoder).join();
    return HttpResult(resp.statusCode, text, const {});
  } finally {
    client.close(force: true);
  }
}

// ---------------------------------------------------------------------- UI -
class FeatureScaffold extends StatelessWidget {
  const FeatureScaffold({
    super.key,
    required this.state,
    required this.titleKey,
    required this.child,
    this.actions,
    this.floatingAction,
  });
  final BrowserState state;
  final String titleKey;
  final Widget child;
  final List<Widget>? actions;
  final Widget? floatingAction;

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: state.rtl ? TextDirection.rtl : TextDirection.ltr,
      child: Scaffold(
        appBar: AppBar(title: Text(tr(state, titleKey)), actions: actions),
        body: SafeArea(child: child),
        floatingActionButton: floatingAction,
      ),
    );
  }
}

/// Frosted-card look with a safe no-blur fallback (plain translucent surface).
class FeatureCard extends StatelessWidget {
  const FeatureCard({super.key, required this.child, this.onTap, this.padding});
  final Widget child;
  final VoidCallback? onTap;
  final EdgeInsetsGeometry? padding;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final card = Container(
      padding: padding ?? const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: scheme.outlineVariant.withValues(alpha: 0.5)),
      ),
      child: child,
    );
    if (onTap == null) return card;
    return PressScale(onTap: onTap!, child: card);
  }
}

/// Press feedback: scale 0.97 with spring-back, no ripple (SPEC rule).
class PressScale extends StatefulWidget {
  const PressScale({super.key, required this.child, required this.onTap});
  final Widget child;
  final VoidCallback onTap;
  @override
  State<PressScale> createState() => _PressScaleState();
}

class _PressScaleState extends State<PressScale> {
  bool _down = false;
  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: (_) => setState(() => _down = true),
      onTapCancel: () => setState(() => _down = false),
      onTapUp: (_) => setState(() => _down = false),
      onTap: widget.onTap,
      child: AnimatedScale(
        scale: _down ? 0.97 : 1.0,
        duration: const Duration(milliseconds: 140),
        curve: Curves.easeOutBack,
        child: widget.child,
      ),
    );
  }
}

class FeatureButton extends StatelessWidget {
  const FeatureButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
    this.filled = true,
  });
  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
  final bool filled;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final content = Row(
      mainAxisSize: MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        if (icon != null) ...[Icon(icon, size: 18), const SizedBox(width: 8)],
        Flexible(child: Text(label, overflow: TextOverflow.ellipsis)),
      ],
    );
    return PressScale(
      onTap: onPressed ?? () {},
      child: Opacity(
        opacity: onPressed == null ? 0.45 : 1,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          decoration: BoxDecoration(
            color: filled ? scheme.primary : scheme.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(14),
          ),
          child: DefaultTextStyle(
            style: TextStyle(
              color: filled ? scheme.onPrimary : scheme.onSurface,
              fontWeight: FontWeight.w600,
            ),
            child: IconTheme(
              data: IconThemeData(
                color: filled ? scheme.onPrimary : scheme.onSurface,
              ),
              child: content,
            ),
          ),
        ),
      ),
    );
  }
}

Future<void> copyText(BrowserState state, String text) async {
  await Clipboard.setData(ClipboardData(text: text));
  state.toast(tr(state, 'copied'));
}

Widget emptyNote(BrowserState state, String key) => Padding(
  padding: const EdgeInsets.all(24),
  child: Center(
    child: Text(
      tr(state, key),
      textAlign: TextAlign.center,
      style: const TextStyle(fontSize: 15, height: 1.5),
    ),
  ),
);

Future<bool> confirmDialog(
  BuildContext context,
  BrowserState state,
  String message,
) async {
  final result = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      content: Text(message),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, false),
          child: Text(tr(state, 'cancel')),
        ),
        TextButton(
          onPressed: () => Navigator.pop(ctx, true),
          child: Text(tr(state, 'confirm')),
        ),
      ],
    ),
  );
  return result == true;
}

const listPhysics = BouncingScrollPhysics();
