// Temporary email via a provider the USER configures (Linux/public
// build): no embedded key, no shared account, feature disabled until
// the user enters their own provider base URL + credentials
// (see mail_config.dart). Works with mail.tm-compatible Hydra APIs.
// Requests are throttled client-side (under 8/s) with exponential
// backoff on HTTP 429 (reusing logic.dart backoffDelay).
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import '../features/logic.dart' show backoffDelay, extractOtpCodes;
import 'mail_config.dart';
import 'store.dart';

/// Serializes requests so at most one starts every [minInterval]
/// (default 150 ms ≈ 6.6/s, safely under mail.tm's 8/s/IP).
class RateLimiter {
  RateLimiter({this.minInterval = const Duration(milliseconds: 150)});
  final Duration minInterval;
  Future<void> _tail = Future.value();
  DateTime _lastStart = DateTime.fromMillisecondsSinceEpoch(0);

  Future<T> run<T>(Future<T> Function() task) {
    final completer = Completer<T>();
    _tail = _tail.then((_) async {
      final wait = minInterval - DateTime.now().difference(_lastStart);
      if (wait > Duration.zero) await Future.delayed(wait);
      _lastStart = DateTime.now();
      try {
        completer.complete(await task());
      } catch (e, st) {
        completer.completeError(e, st);
      }
    });
    return completer.future;
  }
}

class MailMessage {
  MailMessage({
    required this.id,
    required this.from,
    required this.subject,
    required this.intro,
    required this.at,
    this.text = '',
    this.html = '',
  });
  final String id;
  final String from;
  final String subject;
  final String intro;
  final String at;
  String text;
  String html;
  List<String> get otpCodes => extractOtpCodes('$subject\n$text\n$intro');
}

class Mailbox {
  Mailbox(this.address, this.password, this.id);
  final String address;
  final String password;
  final String id;
  Map<String, dynamic> toJson() =>
      {'address': address, 'password': password, 'id': id};
  static Mailbox fromJson(Map<String, dynamic> m) => Mailbox(
      m['address'].toString(), m['password'].toString(), m['id'].toString());
}

class MailTmClient {
  MailTmClient({void Function()? onRateLimited})
      : _onRateLimited = onRateLimited;
  MailProviderConfig? config;
  bool get isConfigured => config?.isConfigured ?? false;
  String get _api => config?.normalizedBaseUrl ?? '';
  final RateLimiter _limiter = RateLimiter();
  final void Function()? _onRateLimited;
  final HttpClient _http = HttpClient()
    ..connectionTimeout = const Duration(seconds: 20);
  String? _token;
  Mailbox? box;

  Future<dynamic> _req(String method, String path,
      {Map<String, dynamic>? body, bool auth = false, int attempt = 0}) {
    return _limiter.run(() async {
      final request = await _http.openUrl(method, Uri.parse('$_api$path'));
      request.headers.set(HttpHeaders.acceptHeader, 'application/json');
      if (body != null) {
        request.headers.contentType = ContentType.json;
        request.write(jsonEncode(body));
      }
      final bearer = _token ??
          ((config?.apiToken.trim().isNotEmpty ?? false)
              ? config!.apiToken.trim()
              : null);
      if (auth && bearer != null) {
        request.headers.set('Authorization', 'Bearer $bearer');
      }
      final response = await request.close();
      final text = await response.transform(utf8.decoder).join();
      if (response.statusCode == 429 && attempt < 5) {
        _onRateLimited?.call();
        await Future.delayed(backoffDelay(attempt));
        return _req(method, path,
            body: body, auth: auth, attempt: attempt + 1);
      }
      if (response.statusCode >= 400) {
        throw HttpException(
            'mail provider $method $path -> ${response.statusCode}');
      }
      return text.isEmpty ? null : jsonDecode(text);
    });
  }

  String _random(int n, String chars) {
    final r = Random.secure();
    return List.generate(n, (_) => chars[r.nextInt(chars.length)]).join();
  }

  /// Restores a saved mailbox (0600 file) and logs in; false if none.
  Future<bool> restore() async {
    if (!isConfigured) return false;
    final saved = await readJsonFile('mailbox.json');
    if (saved is! Map) return false;
    box = Mailbox.fromJson(Map<String, dynamic>.from(saved));
    await _login();
    return true;
  }

  Future<void> create() async {
    if (!isConfigured) {
      throw StateError('temp mail provider not configured');
    }
    // User supplied their own account: use it directly as the mailbox.
    if (config!.accountEmail.trim().isNotEmpty &&
        config!.accountPassword.isNotEmpty) {
      box = Mailbox(config!.accountEmail.trim(),
          config!.accountPassword, '');
      await _login();
      final me = await _req('GET', '/me', auth: true);
      box = Mailbox(box!.address, box!.password, me['id'].toString());
      await writeJsonFile('mailbox.json', box!.toJson(), private: true);
      return;
    }
    final domains = await _req('GET', '/domains');
    final list = (domains['hydra:member'] as List)
        .where((d) => d['isActive'] == true)
        .toList();
    if (list.isEmpty) throw StateError('no provider domain available');
    final domain = list.first['domain'].toString();
    final address =
        'nl${_random(12, 'abcdefghijklmnopqrstuvwxyz0123456789')}@$domain';
    final password = _random(
        24, 'abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789');
    final account = await _req('POST', '/accounts',
        body: {'address': address, 'password': password});
    box = Mailbox(address, password, account['id'].toString());
    await writeJsonFile('mailbox.json', box!.toJson(), private: true);
    await _login();
  }

  Future<void> _login() async {
    final res = await _req('POST', '/token',
        body: {'address': box!.address, 'password': box!.password});
    _token = res['token']?.toString();
  }

  Future<List<MailMessage>> messages() async {
    if (box == null) return [];
    if (_token == null) await _login();
    final res = await _req('GET', '/messages', auth: true);
    final list = (res['hydra:member'] as List?) ?? [];
    return [
      for (final m in list)
        MailMessage(
          id: m['id'].toString(),
          from: (m['from'] as Map?)?['address']?.toString() ?? '',
          subject: m['subject']?.toString() ?? '',
          intro: m['intro']?.toString() ?? '',
          at: m['createdAt']?.toString() ?? '',
        ),
    ];
  }

  Future<MailMessage> message(String id) async {
    final m = await _req('GET', '/messages/$id', auth: true);
    return MailMessage(
      id: m['id'].toString(),
      from: (m['from'] as Map?)?['address']?.toString() ?? '',
      subject: m['subject']?.toString() ?? '',
      intro: m['intro']?.toString() ?? '',
      at: m['createdAt']?.toString() ?? '',
      text: m['text']?.toString() ?? '',
      html: (m['html'] as List?)?.join('\n') ?? '',
    );
  }

  Future<void> deleteMailbox() async {
    if (box != null && _token != null) {
      try {
        await _req('DELETE', '/accounts/${box!.id}', auth: true);
      } catch (_) {
        // Already gone server-side; local cleanup still proceeds.
      }
    }
    box = null;
    _token = null;
    final f = dataFile('mailbox.json');
    if (await f.exists()) await f.delete();
  }
}
