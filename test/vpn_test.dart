/// V2Ray/Xray client tests. Every credential/host below is a clearly
/// fake, locally generated test value (example.com, zero UUIDs) — no
/// real server or share link is ever committed (SPEC.md rule).
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:netline/features/vpn_model.dart';

const fakeUuid = '00000000-0000-4000-8000-000000000001';
const fakePassword = 'test-password-not-real';

String vmessLink() {
  final json = jsonEncode({
    'v': '2',
    'ps': 'Fake VMess',
    'add': 'vmess.example.com',
    'port': '8443',
    'id': fakeUuid,
    'aid': '0',
    'scy': 'auto',
    'net': 'ws',
    'type': 'none',
    'host': 'cdn.example.com',
    'path': '/ws-path',
    'tls': 'tls',
    'sni': 'sni.example.com',
    'alpn': 'h2,http/1.1',
    'fp': 'chrome',
  });
  return 'vmess://${base64.encode(utf8.encode(json))}';
}

void main() {
  group('share link parsing', () {
    test('vmess base64 JSON', () {
      final s = parseShareLink(vmessLink());
      expect(s.protocol, VpnProtocol.vmess);
      expect(s.name, 'Fake VMess');
      expect(s.address, 'vmess.example.com');
      expect(s.port, 8443);
      expect(s.credential, fakeUuid);
      expect(s.network, 'ws');
      expect(s.path, '/ws-path');
      expect(s.host, 'cdn.example.com');
      expect(s.security, 'tls');
      expect(s.sni, 'sni.example.com');
      expect(s.alpn, 'h2,http/1.1');
      expect(s.fingerprint, 'chrome');
      expect(s.validate(), isEmpty);
    });

    test('vless ws+tls with editable SNI', () {
      final s = parseShareLink(
        'vless://$fakeUuid@vless.example.com:443'
        '?encryption=none&security=tls&type=ws&host=cdn.example.com'
        '&path=%2Fvless-path&sni=sni.example.com&allowInsecure=1'
        '#Fake%20VLESS',
      );
      expect(s.protocol, VpnProtocol.vless);
      expect(s.name, 'Fake VLESS');
      expect(s.address, 'vless.example.com');
      expect(s.port, 443);
      expect(s.credential, fakeUuid);
      expect(s.network, 'ws');
      expect(s.path, '/vless-path');
      expect(s.host, 'cdn.example.com');
      expect(s.security, 'tls');
      expect(s.sni, 'sni.example.com');
      expect(s.allowInsecure, isTrue);
    });

    test('vless reality + grpc + flow', () {
      final s = parseShareLink(
        'vless://$fakeUuid@reality.example.com:443'
        '?encryption=none&security=reality&type=grpc&serviceName=grpc-svc'
        '&sni=www.example.com&fp=chrome&pbk=FAKEPUBLICKEY&sid=abcd&spx=%2F'
        '#FakeReality',
      );
      expect(s.security, 'reality');
      expect(s.network, 'grpc');
      expect(s.serviceName, 'grpc-svc');
      expect(s.realityPublicKey, 'FAKEPUBLICKEY');
      expect(s.realityShortId, 'abcd');
      expect(s.validate(), isEmpty);
    });

    test('trojan defaults to TLS', () {
      final s = parseShareLink(
        'trojan://$fakePassword@trojan.example.com:443'
        '?type=tcp&sni=trojan.example.com#FakeTrojan',
      );
      expect(s.protocol, VpnProtocol.trojan);
      expect(s.credential, fakePassword);
      expect(s.security, 'tls');
      expect(s.sni, 'trojan.example.com');
    });

    test('shadowsocks SIP002', () {
      final userInfo =
          base64.encode(utf8.encode('aes-256-gcm:$fakePassword'));
      final s = parseShareLink(
          'ss://$userInfo@ss.example.com:8388#FakeSS');
      expect(s.protocol, VpnProtocol.shadowsocks);
      expect(s.address, 'ss.example.com');
      expect(s.port, 8388);
      expect(s.ssMethod, 'aes-256-gcm');
      expect(s.credential, fakePassword);
      expect(s.name, 'FakeSS');
    });

    test('shadowsocks legacy base64', () {
      final payload = base64.encode(
          utf8.encode('chacha20-poly1305:$fakePassword@ss.example.com:8389'));
      final s = parseShareLink('ss://$payload#LegacyFake');
      expect(s.ssMethod, 'chacha20-poly1305');
      expect(s.credential, fakePassword);
      expect(s.address, 'ss.example.com');
      expect(s.port, 8389);
    });

    test('shadowsocks plain userinfo and IPv6 host', () {
      final s = parseShareLink(
          'ss://aes-128-gcm:$fakePassword@[2001:db8::1]:8388#V6Fake');
      expect(s.address, '2001:db8::1');
      expect(s.port, 8388);
      expect(s.ssMethod, 'aes-128-gcm');
    });

    test('multi-line paste skips junk lines', () {
      final servers = parseShareLinks(
        'not a link\n${vmessLink()}\n\n'
        'trojan://$fakePassword@trojan.example.com:443#T\n',
      );
      expect(servers, hasLength(2));
    });

    test('rejects unknown scheme and empty paste', () {
      expect(() => parseShareLink('http://example.com'),
          throwsFormatException);
      expect(() => parseShareLinks('hello'), throwsFormatException);
    });
  });

  group('field editing round-trip', () {
    test('edited fields survive toJson/fromJson and link rebuild', () {
      final s = parseShareLink(
        'vless://$fakeUuid@vless.example.com:443'
        '?encryption=none&security=tls&type=ws&path=%2Fold&sni=old.example.com#Old',
      );
      s
        ..name = 'Edited'
        ..address = 'edited.example.com'
        ..port = 2053
        ..network = 'grpc'
        ..serviceName = 'edited-svc'
        ..path = ''
        ..sni = 'new-sni.example.com'
        ..allowInsecure = true;
      final restored = VpnServer.fromJson(
          jsonDecode(jsonEncode(s.toJson())) as Map<String, dynamic>);
      expect(restored.name, 'Edited');
      expect(restored.address, 'edited.example.com');
      expect(restored.port, 2053);
      expect(restored.network, 'grpc');
      expect(restored.serviceName, 'edited-svc');
      expect(restored.sni, 'new-sni.example.com');
      expect(restored.allowInsecure, isTrue);

      final reparsed = parseShareLink(buildShareLink(restored));
      expect(reparsed.address, 'edited.example.com');
      expect(reparsed.port, 2053);
      expect(reparsed.network, 'grpc');
      expect(reparsed.serviceName, 'edited-svc');
      expect(reparsed.sni, 'new-sni.example.com');
      expect(reparsed.credential, fakeUuid);
    });

    test('vmess and ss links rebuild and reparse', () {
      final vmess = parseShareLink(vmessLink());
      final vmess2 = parseShareLink(buildShareLink(vmess));
      expect(vmess2.address, vmess.address);
      expect(vmess2.path, vmess.path);
      expect(vmess2.sni, vmess.sni);

      final ss = VpnServer(
        id: 'x',
        name: 'FakeSS',
        protocol: VpnProtocol.shadowsocks,
        address: 'ss.example.com',
        port: 8388,
        credential: fakePassword,
        ssMethod: 'aes-256-gcm',
      );
      final ss2 = parseShareLink(buildShareLink(ss));
      expect(ss2.ssMethod, 'aes-256-gcm');
      expect(ss2.credential, fakePassword);
      expect(ss2.port, 8388);
    });

    test('validation catches empty address/port/credential', () {
      final s = VpnServer(id: 'x', address: '', port: 0, credential: '');
      expect(s.validate(),
          containsAll(['addressEmpty', 'portRange', 'credentialEmpty']));
    });
  });

  group('xray config generation', () {
    test('browser mode: loopback SOCKS inbound, no TUN', () {
      final s = parseShareLink(vmessLink());
      final config = buildXrayConfig(s,
          mode: VpnMode.browser, dnsServers: ['1.1.1.1', '1.0.0.1']);
      final inbounds = config['inbounds'] as List;
      expect(inbounds, hasLength(1));
      final socks = inbounds.first as Map;
      expect(socks['protocol'], 'socks');
      expect(socks['listen'], '127.0.0.1');
      expect(socks['port'], kSocksPort);

      final outbounds = config['outbounds'] as List;
      final proxy = outbounds.first as Map;
      expect(proxy['protocol'], 'vmess');
      final vnext = (proxy['settings'] as Map)['vnext'] as List;
      expect((vnext.first as Map)['address'], 'vmess.example.com');
      final stream = proxy['streamSettings'] as Map;
      expect(stream['network'], 'ws');
      expect((stream['wsSettings'] as Map)['path'], '/ws-path');
      expect(stream['security'], 'tls');
      expect((stream['tlsSettings'] as Map)['serverName'],
          'sni.example.com');

      expect((config['dns'] as Map)['servers'], ['1.1.1.1', '1.0.0.1']);
      // DNS interception rule present, pointing at the dns outbound.
      final rules = (config['routing'] as Map)['rules'] as List;
      expect(
        rules.any((r) =>
            (r as Map)['port'] == '53' && r['outboundTag'] == 'dns-out'),
        isTrue,
      );
      // Whole config is JSON-encodable.
      expect(() => jsonEncode(config), returnsNormally);
    });

    test('device mode adds TUN inbound alongside SOCKS', () {
      final s = parseShareLink(
          'trojan://$fakePassword@trojan.example.com:443?sni=trojan.example.com#T');
      final config = buildXrayConfig(s,
          mode: VpnMode.device, dnsServers: ['https://dns.example/dns-query']);
      final inbounds = config['inbounds'] as List;
      expect(inbounds, hasLength(2));
      expect(
          inbounds.any((i) => (i as Map)['protocol'] == 'tun'), isTrue);
      final proxy = (config['outbounds'] as List).first as Map;
      expect(proxy['protocol'], 'trojan');
      final servers = (proxy['settings'] as Map)['servers'] as List;
      expect((servers.first as Map)['password'], fakePassword);
    });

    test('shadowsocks outbound + grpc/reality stream settings', () {
      final ss = VpnServer(
        id: 'x',
        protocol: VpnProtocol.shadowsocks,
        address: 'ss.example.com',
        port: 8388,
        credential: fakePassword,
        ssMethod: 'chacha20-poly1305',
      );
      final config = buildXrayConfig(ss,
          mode: VpnMode.browser, dnsServers: const []);
      final proxy = (config['outbounds'] as List).first as Map;
      expect(proxy['protocol'], 'shadowsocks');
      final server =
          ((proxy['settings'] as Map)['servers'] as List).first as Map;
      expect(server['method'], 'chacha20-poly1305');
      // Empty DNS choice falls back to a resolver, never empty.
      expect((config['dns'] as Map)['servers'], isNotEmpty);

      final reality = parseShareLink(
        'vless://$fakeUuid@reality.example.com:443'
        '?security=reality&type=grpc&serviceName=svc&sni=www.example.com'
        '&pbk=FAKEPUBLICKEY&sid=abcd#R',
      );
      final rConfig = buildXrayConfig(reality,
          mode: VpnMode.browser, dnsServers: ['9.9.9.9']);
      final rProxy = (rConfig['outbounds'] as List).first as Map;
      final stream = rProxy['streamSettings'] as Map;
      expect(stream['security'], 'reality');
      expect((stream['realitySettings'] as Map)['publicKey'],
          'FAKEPUBLICKEY');
      expect((stream['grpcSettings'] as Map)['serviceName'], 'svc');
    });
  });

  group('log scrubbing', () {
    test('uuids, links and known secrets are hidden', () {
      final line = scrubSecrets(
        'dial vless://$fakeUuid@host.example.com failed for $fakeUuid '
        'password $fakePassword',
        knownSecrets: [fakePassword],
      );
      expect(line.contains(fakeUuid), isFalse);
      expect(line.contains(fakePassword), isFalse);
      expect(line.contains('vless://'), isFalse);
    });
  });
}
