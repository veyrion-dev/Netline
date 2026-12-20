// Netline Linux desktop logic tests (pure Dart, no native engine).
import 'package:flutter_test/flutter_test.dart';
import 'package:netline/desktop/blocklist.dart';
import 'package:netline/desktop/mail.dart';
import 'package:netline/desktop/mail_config.dart';
import 'package:netline/desktop/strings.dart';
import 'package:netline/desktop/url_util.dart';
import 'package:netline/desktop/vault.dart';
import 'package:netline/features/logic.dart'
    show encryptSyncPackage, decryptSyncPackage;
import 'package:netline/features/vpn_model.dart';

void main() {
  group('address bar', () {
    final ddg = engineById('duckduckgo');
    test('host-like input becomes https', () {
      expect(normalizeInput('example.com', ddg), 'https://example.com');
      expect(normalizeInput('sub.example.co.uk/path?q=1', ddg),
          'https://sub.example.co.uk/path?q=1');
      expect(normalizeInput('192.168.1.1:8080', ddg),
          'https://192.168.1.1:8080');
    });
    test('localhost is http', () {
      expect(normalizeInput('localhost:3000', ddg), 'http://localhost:3000');
    });
    test('explicit schemes pass through', () {
      expect(normalizeInput('https://a.b/c', ddg), 'https://a.b/c');
      expect(normalizeInput('about:blank', ddg), 'about:blank');
    });
    test('free text becomes a search', () {
      expect(normalizeInput('hello world', ddg),
          'https://duckduckgo.com/?q=hello+world');
      expect(normalizeInput('  ', ddg), 'about:blank');
    });
  });

  group('shield blocklist', () {
    test('exact and subdomain matches', () {
      expect(isHostBlocked('doubleclick.net'), isTrue);
      expect(isHostBlocked('ads.doubleclick.net'), isTrue);
      expect(isHostBlocked('notdoubleclick.net'), isFalse);
      expect(isHostBlocked('example.com'), isFalse);
      expect(isHostBlocked(''), isFalse);
    });
    test('blocklist has no duplicates or schemes', () {
      expect(kBlockDomains.toSet().length, kBlockDomains.length);
      for (final d in kBlockDomains) {
        expect(d.contains('/'), isFalse, reason: d);
        expect(d, d.toLowerCase(), reason: d);
      }
    });
  });

  group('vault crypto (shared with Android logic)', () {
    test('envelope roundtrip, wrong password fails', () {
      final env = encryptSyncPackage('[{"site":"x"}]', 'master-123',
          iterations: 1000);
      expect(env.contains('master-123'), isFalse);
      expect(decryptSyncPackage(env, 'master-123'), '[{"site":"x"}]');
      expect(() => decryptSyncPackage(env, 'wrong'),
          throwsA(isA<FormatException>()));
    });
    test('autofill script JSON-escapes credentials', () {
      final script = autofillScript('a"b', "p'\\w");
      expect(script.contains(r'"a\"b"'), isTrue);
      expect(script.contains('input[type="password"]'), isTrue);
    });
    test('generated passwords are long and varied', () {
      final a = generatePassword();
      final b = generatePassword();
      expect(a.length, 20);
      expect(a, isNot(b));
    });
  });

  group('mail rate limiter', () {
    test('serializes under 8 req/s', () async {
      final limiter =
          RateLimiter(minInterval: const Duration(milliseconds: 60));
      final starts = <int>[];
      final sw = Stopwatch()..start();
      await Future.wait([
        for (var i = 0; i < 4; i++)
          limiter.run(() async => starts.add(sw.elapsedMilliseconds)),
      ]);
      expect(starts.length, 4);
      for (var i = 1; i < starts.length; i++) {
        expect(starts[i] - starts[i - 1], greaterThanOrEqualTo(50));
      }
    });
  });

  group('vpn config (shared model)', () {
    test('browser-mode Xray config has loopback SOCKS, no TUN', () {
      final server = parseShareLink(
          'vless://00000000-0000-0000-0000-000000000000@example.com:443'
          '?security=tls&sni=example.com#test');
      final config = buildXrayConfig(server,
          mode: VpnMode.browser, dnsServers: ['1.1.1.1']);
      final inbounds = config['inbounds'] as List;
      expect(inbounds.length, 1);
      expect(inbounds.first['protocol'], 'socks');
      expect(inbounds.first['listen'], kSocksHost);
      expect(inbounds.first['port'], kSocksPort);
    });
    test('scrubSecrets hides credentials and links', () {
      const uuid = '11111111-2222-3333-4444-555555555555';
      final out = scrubSecrets('dial vless://$uuid@h:443 pw=hunter2',
          knownSecrets: ['hunter2']);
      expect(out.contains(uuid), isFalse);
      expect(out.contains('hunter2'), isFalse);
    });
  });

  group('mail provider config (user credentials only)', () {
    test('disabled until base URL + token or account entered', () {
      expect(MailProviderConfig().isConfigured, isFalse);
      expect(
          MailProviderConfig(baseUrl: 'https://api.example.com')
              .isConfigured,
          isFalse);
      expect(
          MailProviderConfig(
                  baseUrl: 'https://api.example.com/', apiToken: 'k')
              .isConfigured,
          isTrue);
      expect(
          MailProviderConfig(
                  baseUrl: 'https://api.example.com',
                  accountEmail: 'a@b.c',
                  accountPassword: 'p')
              .normalizedBaseUrl,
          'https://api.example.com');
    });
    test('client refuses to create without configuration', () async {
      final client = MailTmClient();
      expect(client.isConfigured, isFalse);
      expect(client.create(), throwsA(isA<StateError>()));
    });
  });

  group('strings', () {
    test('arabic and english resolve for core keys', () {
      for (final key in [
        'newTab', 'shield', 'bookmarks', 'history', 'passwords',
        'tempMail', 'vpn', 'settings', 'killSwitchActive',
      ]) {
        expect(DStrings('en').t(key), isNot(key), reason: 'en $key');
        expect(DStrings('ar').t(key), isNot(key), reason: 'ar $key');
      }
    });
  });
}
