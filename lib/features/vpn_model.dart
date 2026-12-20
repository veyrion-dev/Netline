/// Netline V2Ray/Xray client — pure model, share-link parsing and Xray
/// config generation. No Flutter imports: fully unit-testable.
///
/// Security rules:
/// - No bundled server, share link, free-server list, payload generator or
///   host checker anywhere in this feature. Every server here was typed or
///   pasted by the user.
/// - Credentials (UUID/password) live only inside the Keystore-encrypted
///   server list and the config JSON handed to the local core. They are
///   never logged; [scrubSecrets] guards every log line.
import 'dart:convert';

/// Fixed loopback SOCKS5 port the Xray core listens on in browser mode
/// (and alongside the TUN in device mode). Documented in docs/vpn.md.
const int kSocksPort = 10808;
const String kSocksHost = '127.0.0.1';

/// Dead loopback port used by the kill switch: the shield points Gecko at
/// a SOCKS endpoint where nothing listens, so browser traffic fails closed
/// instead of leaking direct when the tunnel is down.
const int kKillSwitchPort = 10809;

enum VpnProtocol { vmess, vless, trojan, shadowsocks }

extension VpnProtocolName on VpnProtocol {
  String get label => switch (this) {
        VpnProtocol.vmess => 'VMess',
        VpnProtocol.vless => 'VLESS',
        VpnProtocol.trojan => 'Trojan',
        VpnProtocol.shadowsocks => 'Shadowsocks',
      };
  String get scheme => switch (this) {
        VpnProtocol.vmess => 'vmess',
        VpnProtocol.vless => 'vless',
        VpnProtocol.trojan => 'trojan',
        VpnProtocol.shadowsocks => 'ss',
      };
}

/// One user-owned server. Every field is editable in the UI.
class VpnServer {
  VpnServer({
    required this.id,
    this.name = '',
    this.protocol = VpnProtocol.vless,
    this.address = '',
    this.port = 443,
    this.credential = '', // UUID (vmess/vless) or password (trojan/ss)
    this.alterId = 0, // vmess only
    this.encryption = 'auto', // vmess security / vless encryption
    this.flow = '', // vless only, e.g. xtls-rprx-vision
    this.network = 'tcp', // tcp | ws | grpc
    this.path = '', // ws path / tcp http path
    this.host = '', // ws Host header / tcp http Host
    this.serviceName = '', // grpc
    this.headerType = 'none', // tcp: none | http
    this.security = 'none', // none | tls | reality
    this.sni = '',
    this.allowInsecure = false,
    this.alpn = '',
    this.fingerprint = '',
    this.realityPublicKey = '',
    this.realityShortId = '',
    this.realitySpiderX = '',
    this.ssMethod = 'aes-256-gcm', // shadowsocks only
    this.ssPlugin = '', // shadowsocks SIP002 plugin (preserved, see docs)
  });

  String id;
  String name;
  VpnProtocol protocol;
  String address;
  int port;
  String credential;
  int alterId;
  String encryption;
  String flow;
  String network;
  String path;
  String host;
  String serviceName;
  String headerType;
  String security;
  String sni;
  bool allowInsecure;
  String alpn;
  String fingerprint;
  String realityPublicKey;
  String realityShortId;
  String realitySpiderX;
  String ssMethod;
  String ssPlugin;

  bool get tlsEnabled => security == 'tls' || security == 'reality';

  String get displayName =>
      name.trim().isNotEmpty ? name.trim() : '$address:$port';

  /// Validation errors as stable codes the UI translates; empty = valid.
  List<String> validate() {
    final errors = <String>[];
    if (address.trim().isEmpty) errors.add('addressEmpty');
    if (port < 1 || port > 65535) errors.add('portRange');
    if (credential.isEmpty) errors.add('credentialEmpty');
    if (!['tcp', 'ws', 'grpc'].contains(network)) errors.add('networkBad');
    if (protocol == VpnProtocol.shadowsocks && ssMethod.trim().isEmpty) {
      errors.add('ssMethodEmpty');
    }
    if (security == 'reality' && realityPublicKey.trim().isEmpty) {
      errors.add('realityKeyEmpty');
    }
    return errors;
  }

  VpnServer copy() => VpnServer.fromJson(toJson());

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'protocol': protocol.name,
        'address': address,
        'port': port,
        'credential': credential,
        'alterId': alterId,
        'encryption': encryption,
        'flow': flow,
        'network': network,
        'path': path,
        'host': host,
        'serviceName': serviceName,
        'headerType': headerType,
        'security': security,
        'sni': sni,
        'allowInsecure': allowInsecure,
        'alpn': alpn,
        'fingerprint': fingerprint,
        'realityPublicKey': realityPublicKey,
        'realityShortId': realityShortId,
        'realitySpiderX': realitySpiderX,
        'ssMethod': ssMethod,
        'ssPlugin': ssPlugin,
      };

  factory VpnServer.fromJson(Map<String, dynamic> j) => VpnServer(
        id: j['id']?.toString() ?? '',
        name: j['name']?.toString() ?? '',
        protocol: VpnProtocol.values.firstWhere(
          (p) => p.name == j['protocol'],
          orElse: () => VpnProtocol.vless,
        ),
        address: j['address']?.toString() ?? '',
        port: (j['port'] as num?)?.toInt() ?? 443,
        credential: j['credential']?.toString() ?? '',
        alterId: (j['alterId'] as num?)?.toInt() ?? 0,
        encryption: j['encryption']?.toString() ?? 'auto',
        flow: j['flow']?.toString() ?? '',
        network: j['network']?.toString() ?? 'tcp',
        path: j['path']?.toString() ?? '',
        host: j['host']?.toString() ?? '',
        serviceName: j['serviceName']?.toString() ?? '',
        headerType: j['headerType']?.toString() ?? 'none',
        security: j['security']?.toString() ?? 'none',
        sni: j['sni']?.toString() ?? '',
        allowInsecure: j['allowInsecure'] == true,
        alpn: j['alpn']?.toString() ?? '',
        fingerprint: j['fingerprint']?.toString() ?? '',
        realityPublicKey: j['realityPublicKey']?.toString() ?? '',
        realityShortId: j['realityShortId']?.toString() ?? '',
        realitySpiderX: j['realitySpiderX']?.toString() ?? '',
        ssMethod: j['ssMethod']?.toString() ?? 'aes-256-gcm',
        ssPlugin: j['ssPlugin']?.toString() ?? '',
      );
}

// ------------------------------------------------------------ share links -

String _b64DecodeLoose(String s) {
  var t = s.trim().replaceAll('-', '+').replaceAll('_', '/');
  while (t.length % 4 != 0) {
    t += '=';
  }
  return utf8.decode(base64.decode(t));
}

String _b64Encode(String s) => base64.encode(utf8.encode(s));

bool _truthy(String? v) =>
    v == '1' || v?.toLowerCase() == 'true' || v?.toLowerCase() == 'yes';

int _asInt(Object? v, int fallback) {
  if (v is num) return v.toInt();
  return int.tryParse(v?.toString() ?? '') ?? fallback;
}

String _newId() =>
    'srv-${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}';

/// Parses one share link. Throws [FormatException] with a stable code.
VpnServer parseShareLink(String raw) {
  final link = raw.trim();
  final lower = link.toLowerCase();
  if (lower.startsWith('vmess://')) return _parseVmess(link.substring(8));
  if (lower.startsWith('vless://')) return _parseUriStyle(link, VpnProtocol.vless);
  if (lower.startsWith('trojan://')) {
    return _parseUriStyle(link, VpnProtocol.trojan);
  }
  if (lower.startsWith('ss://')) return _parseShadowsocks(link);
  throw const FormatException('unsupportedScheme');
}

/// Parses every share link found in [text] (paste / imported file may hold
/// several lines). Lines that are not links are skipped; if none parse,
/// throws [FormatException].
List<VpnServer> parseShareLinks(String text) {
  final out = <VpnServer>[];
  for (final line in text.split(RegExp(r'[\r\n]+'))) {
    final t = line.trim();
    if (t.isEmpty) continue;
    try {
      out.add(parseShareLink(t));
    } on FormatException {
      // Not a link line; keep scanning the rest of the paste/file.
    }
  }
  if (out.isEmpty) throw const FormatException('noLinksFound');
  return out;
}

VpnServer _parseVmess(String body) {
  // Some clients append #name after the base64 payload.
  var payload = body;
  var fragName = '';
  final hash = payload.indexOf('#');
  if (hash >= 0) {
    fragName = Uri.decodeComponent(payload.substring(hash + 1));
    payload = payload.substring(0, hash);
  }
  final Map<String, dynamic> j;
  try {
    final decoded = jsonDecode(_b64DecodeLoose(payload));
    if (decoded is! Map) throw const FormatException('vmessBadJson');
    j = decoded.map((k, v) => MapEntry(k.toString(), v));
  } on FormatException {
    rethrow;
  } catch (_) {
    throw const FormatException('vmessBadBase64');
  }
  String s(String k) => j[k]?.toString() ?? '';
  final tls = s('tls').toLowerCase();
  final server = VpnServer(
    id: _newId(),
    name: s('ps').isNotEmpty ? s('ps') : fragName,
    protocol: VpnProtocol.vmess,
    address: s('add'),
    port: _asInt(j['port'], 443),
    credential: s('id'),
    alterId: _asInt(j['aid'], 0),
    encryption: s('scy').isEmpty ? 'auto' : s('scy'),
    network: s('net').isEmpty ? 'tcp' : s('net').toLowerCase(),
    path: s('path'),
    host: s('host'),
    serviceName: s('path'), // grpc carries serviceName in "path" in vmess JSON
    headerType: s('type').isEmpty ? 'none' : s('type').toLowerCase(),
    security: tls == 'tls' ? 'tls' : 'none',
    sni: s('sni'),
    allowInsecure: _truthy(s('allowInsecure')),
    alpn: s('alpn'),
    fingerprint: s('fp'),
  );
  if (server.network != 'grpc') server.serviceName = '';
  if (server.network == 'grpc') server.path = '';
  return server;
}

VpnServer _parseUriStyle(String link, VpnProtocol protocol) {
  final uri = Uri.tryParse(link);
  if (uri == null || uri.host.isEmpty) {
    throw const FormatException('badUri');
  }
  final q = uri.queryParameters;
  String qp(List<String> keys) {
    for (final k in keys) {
      final v = q[k];
      if (v != null && v.isNotEmpty) return v;
    }
    return '';
  }

  final securityRaw = qp(['security']).toLowerCase();
  final server = VpnServer(
    id: _newId(),
    name: uri.fragment.isEmpty ? '' : Uri.decodeComponent(uri.fragment),
    protocol: protocol,
    address: uri.host,
    port: uri.hasPort ? uri.port : 443,
    credential: Uri.decodeComponent(uri.userInfo),
    encryption: protocol == VpnProtocol.vless
        ? (qp(['encryption']).isEmpty ? 'none' : qp(['encryption']))
        : 'auto',
    flow: qp(['flow']),
    network: (qp(['type', 'network']).isEmpty
            ? 'tcp'
            : qp(['type', 'network']))
        .toLowerCase(),
    path: qp(['path']),
    host: qp(['host']),
    serviceName: qp(['serviceName', 'service_name']),
    headerType:
        qp(['headerType']).isEmpty ? 'none' : qp(['headerType']).toLowerCase(),
    // Trojan is TLS by definition unless the link says otherwise.
    security: securityRaw.isNotEmpty
        ? securityRaw
        : (protocol == VpnProtocol.trojan ? 'tls' : 'none'),
    sni: qp(['sni', 'peer']),
    allowInsecure: _truthy(qp(['allowInsecure', 'allow_insecure', 'insecure'])),
    alpn: qp(['alpn']),
    fingerprint: qp(['fp', 'fingerprint']),
    realityPublicKey: qp(['pbk', 'publicKey']),
    realityShortId: qp(['sid', 'shortId']),
    realitySpiderX: qp(['spx', 'spiderX']),
  );
  if (server.network == 'grpc' && server.serviceName.isEmpty) {
    server.serviceName = server.path;
    server.path = '';
  }
  return server;
}

VpnServer _parseShadowsocks(String link) {
  var rest = link.substring(5);
  var name = '';
  final hash = rest.indexOf('#');
  if (hash >= 0) {
    name = Uri.decodeComponent(rest.substring(hash + 1));
    rest = rest.substring(0, hash);
  }
  var plugin = '';
  final qMark = rest.indexOf('?');
  if (qMark >= 0) {
    final query = Uri.splitQueryString(rest.substring(qMark + 1));
    plugin = query['plugin'] ?? '';
    rest = rest.substring(0, qMark);
  }
  rest = rest.replaceAll(RegExp(r'/+$'), '');

  String method, password, host;
  int port;
  final at = rest.lastIndexOf('@');
  if (at >= 0) {
    // SIP002: ss://base64(method:password)@host:port
    //     or: ss://method:password@host:port (plain, percent-encoded)
    final userInfo = rest.substring(0, at);
    final hostPort = rest.substring(at + 1);
    String decoded;
    if (userInfo.contains(':')) {
      decoded = Uri.decodeComponent(userInfo);
    } else {
      try {
        decoded = _b64DecodeLoose(Uri.decodeComponent(userInfo));
      } catch (_) {
        throw const FormatException('ssBadUserInfo');
      }
    }
    final colon = decoded.indexOf(':');
    if (colon < 0) throw const FormatException('ssBadUserInfo');
    method = decoded.substring(0, colon);
    password = decoded.substring(colon + 1);
    final hp = _splitHostPort(hostPort);
    host = hp.$1;
    port = hp.$2;
  } else {
    // Legacy: ss://base64(method:password@host:port)
    final String decoded;
    try {
      decoded = _b64DecodeLoose(rest);
    } catch (_) {
      throw const FormatException('ssBadBase64');
    }
    final innerAt = decoded.lastIndexOf('@');
    if (innerAt < 0) throw const FormatException('ssBadLegacy');
    final cred = decoded.substring(0, innerAt);
    final colon = cred.indexOf(':');
    if (colon < 0) throw const FormatException('ssBadLegacy');
    method = cred.substring(0, colon);
    password = cred.substring(colon + 1);
    final hp = _splitHostPort(decoded.substring(innerAt + 1));
    host = hp.$1;
    port = hp.$2;
  }
  return VpnServer(
    id: _newId(),
    name: name,
    protocol: VpnProtocol.shadowsocks,
    address: host,
    port: port,
    credential: password,
    ssMethod: method,
    ssPlugin: plugin,
    network: 'tcp',
    security: 'none',
  );
}

(String, int) _splitHostPort(String hostPort) {
  var hp = hostPort.trim();
  if (hp.startsWith('[')) {
    final close = hp.indexOf(']');
    if (close < 0) throw const FormatException('badHostPort');
    final host = hp.substring(1, close);
    final rest = hp.substring(close + 1);
    final port = rest.startsWith(':') ? int.tryParse(rest.substring(1)) : null;
    if (port == null) throw const FormatException('badHostPort');
    return (host, port);
  }
  final colon = hp.lastIndexOf(':');
  if (colon < 0) throw const FormatException('badHostPort');
  final port = int.tryParse(hp.substring(colon + 1));
  if (port == null) throw const FormatException('badHostPort');
  return (hp.substring(0, colon), port);
}

/// Regenerates a share link from the (possibly edited) model, for the
/// copy-link action. The result contains the credential — it goes to the
/// clipboard only at the user's explicit tap, never to a log.
String buildShareLink(VpnServer s) {
  final name = Uri.encodeComponent(s.displayName);
  final hostPart = s.address.contains(':') ? '[${s.address}]' : s.address;
  switch (s.protocol) {
    case VpnProtocol.vmess:
      final j = <String, dynamic>{
        'v': '2',
        'ps': s.name,
        'add': s.address,
        'port': '${s.port}',
        'id': s.credential,
        'aid': '${s.alterId}',
        'scy': s.encryption,
        'net': s.network,
        'type': s.headerType,
        'host': s.host,
        'path': s.network == 'grpc' ? s.serviceName : s.path,
        'tls': s.security == 'tls' ? 'tls' : '',
        'sni': s.sni,
        'alpn': s.alpn,
        'fp': s.fingerprint,
      };
      return 'vmess://${_b64Encode(jsonEncode(j))}';
    case VpnProtocol.vless:
    case VpnProtocol.trojan:
      final q = <String, String>{
        if (s.protocol == VpnProtocol.vless) 'encryption': s.encryption,
        'security': s.security,
        'type': s.network,
        if (s.host.isNotEmpty) 'host': s.host,
        if (s.path.isNotEmpty) 'path': s.path,
        if (s.serviceName.isNotEmpty) 'serviceName': s.serviceName,
        if (s.headerType != 'none') 'headerType': s.headerType,
        if (s.sni.isNotEmpty) 'sni': s.sni,
        if (s.allowInsecure) 'allowInsecure': '1',
        if (s.alpn.isNotEmpty) 'alpn': s.alpn,
        if (s.fingerprint.isNotEmpty) 'fp': s.fingerprint,
        if (s.flow.isNotEmpty) 'flow': s.flow,
        if (s.realityPublicKey.isNotEmpty) 'pbk': s.realityPublicKey,
        if (s.realityShortId.isNotEmpty) 'sid': s.realityShortId,
        if (s.realitySpiderX.isNotEmpty) 'spx': s.realitySpiderX,
      };
      final query = q.entries
          .map((e) =>
              '${Uri.encodeQueryComponent(e.key)}=${Uri.encodeQueryComponent(e.value)}')
          .join('&');
      return '${s.protocol.scheme}://${Uri.encodeComponent(s.credential)}'
          '@$hostPart:${s.port}?$query#$name';
    case VpnProtocol.shadowsocks:
      final userInfo = _b64Encode('${s.ssMethod}:${s.credential}')
          .replaceAll('=', '');
      final plugin = s.ssPlugin.isEmpty
          ? ''
          : '?plugin=${Uri.encodeQueryComponent(s.ssPlugin)}';
      return 'ss://$userInfo@$hostPart:${s.port}$plugin#$name';
  }
}

// ------------------------------------------------------------------- DNS --

/// A DNS choice. [servers] are handed to Xray's DNS module verbatim
/// (plain IPs or DoH URLs). These are resolver choices the user picks,
/// not proxy servers.
class DnsChoice {
  const DnsChoice(this.id, this.label, this.servers);
  final String id;
  final String label;
  final List<String> servers;
}

const List<DnsChoice> kDnsChoices = [
  DnsChoice('cloudflare', 'Cloudflare (1.1.1.1)', ['1.1.1.1', '1.0.0.1']),
  DnsChoice('google', 'Google (8.8.8.8)', ['8.8.8.8', '8.8.4.4']),
  DnsChoice('quad9', 'Quad9 (9.9.9.9)', ['9.9.9.9', '149.112.112.112']),
  DnsChoice('cloudflare-doh', 'Cloudflare DoH',
      ['https://cloudflare-dns.com/dns-query']),
  DnsChoice('google-doh', 'Google DoH', ['https://dns.google/dns-query']),
  DnsChoice('custom', 'Custom', []),
];

// --------------------------------------------------------- Xray config ----

enum VpnMode { browser, device }

/// Builds the complete Xray config JSON for [server].
///
/// Browser mode: one loopback SOCKS5 inbound on [kSocksPort]; Gecko is
/// pointed at it through the shield's `setProxy` command.
/// Device mode: the same SOCKS inbound (Netline itself is excluded from
/// the Android VPN so the core's own sockets cannot loop, therefore the
/// browser still goes through SOCKS) plus a `tun` inbound fed by the
/// VpnService file descriptor for every other app.
Map<String, dynamic> buildXrayConfig(
  VpnServer server, {
  required VpnMode mode,
  required List<String> dnsServers,
}) {
  final dns = dnsServers.where((d) => d.trim().isNotEmpty).toList();
  final inbounds = <Map<String, dynamic>>[
    {
      'tag': 'socks',
      'listen': kSocksHost,
      'port': kSocksPort,
      'protocol': 'socks',
      'settings': {'auth': 'noauth', 'udp': true},
      'sniffing': {
        'enabled': true,
        'destOverride': ['http', 'tls', 'quic'],
        'routeOnly': false,
      },
    },
    if (mode == VpnMode.device)
      {
        'tag': 'tun',
        'protocol': 'tun',
        'settings': {'name': 'xray0', 'mtu': 1500},
        'sniffing': {
          'enabled': true,
          'destOverride': ['http', 'tls', 'quic'],
          'routeOnly': false,
        },
      },
  ];

  return {
    'log': {'loglevel': 'warning'},
    'dns': {
      'servers': dns.isEmpty ? ['1.1.1.1'] : dns,
      'queryStrategy': 'UseIP',
      'disableCache': false,
    },
    'inbounds': inbounds,
    'outbounds': [
      _proxyOutbound(server),
      {
        'tag': 'direct',
        'protocol': 'freedom',
        'settings': {'domainStrategy': 'UseIP'},
      },
      {
        'tag': 'block',
        'protocol': 'blackhole',
        'settings': {
          'response': {'type': 'http'}
        },
      },
      {'tag': 'dns-out', 'protocol': 'dns'},
    ],
    'routing': {
      'domainStrategy': 'IPIfNonMatch',
      'rules': [
        // All DNS from the browser SOCKS / device TUN is answered by
        // Xray's DNS module with the user's chosen resolver, inside the
        // tunnel — no direct DNS leak.
        {
          'type': 'field',
          'inboundTag': ['socks', if (mode == VpnMode.device) 'tun'],
          'port': '53',
          'outboundTag': 'dns-out',
        },
        // Loopback stays local.
        {
          'type': 'field',
          'ip': ['127.0.0.0/8', '::1/128'],
          'outboundTag': 'direct',
        },
      ],
    },
  };
}

Map<String, dynamic> _proxyOutbound(VpnServer s) {
  final Map<String, dynamic> settings = switch (s.protocol) {
    VpnProtocol.vmess => {
        'vnext': [
          {
            'address': s.address,
            'port': s.port,
            'users': [
              {
                'id': s.credential,
                'alterId': s.alterId,
                'security': s.encryption.isEmpty ? 'auto' : s.encryption,
              }
            ],
          }
        ],
      },
    VpnProtocol.vless => {
        'vnext': [
          {
            'address': s.address,
            'port': s.port,
            'users': [
              {
                'id': s.credential,
                'encryption': s.encryption.isEmpty ? 'none' : s.encryption,
                if (s.flow.isNotEmpty) 'flow': s.flow,
              }
            ],
          }
        ],
      },
    VpnProtocol.trojan => {
        'servers': [
          {'address': s.address, 'port': s.port, 'password': s.credential}
        ],
      },
    VpnProtocol.shadowsocks => {
        'servers': [
          {
            'address': s.address,
            'port': s.port,
            'method': s.ssMethod,
            'password': s.credential,
          }
        ],
      },
  };
  return {
    'tag': 'proxy',
    'protocol': s.protocol == VpnProtocol.shadowsocks
        ? 'shadowsocks'
        : s.protocol.name,
    'settings': settings,
    'streamSettings': _streamSettings(s),
    'mux': {'enabled': false},
  };
}

Map<String, dynamic> _streamSettings(VpnServer s) {
  final out = <String, dynamic>{'network': s.network};
  switch (s.network) {
    case 'ws':
      out['wsSettings'] = {
        'path': s.path.isEmpty ? '/' : s.path,
        if (s.host.isNotEmpty) 'headers': {'Host': s.host},
      };
    case 'grpc':
      out['grpcSettings'] = {
        'serviceName': s.serviceName,
        'multiMode': false,
      };
    default: // tcp
      if (s.headerType == 'http') {
        out['tcpSettings'] = {
          'header': {
            'type': 'http',
            'request': {
              'path': [s.path.isEmpty ? '/' : s.path],
              if (s.host.isNotEmpty)
                'headers': {
                  'Host': [s.host]
                },
            },
          },
        };
      }
  }
  if (s.security == 'tls') {
    out['security'] = 'tls';
    out['tlsSettings'] = {
      'serverName': s.sni.isNotEmpty
          ? s.sni
          : (s.host.isNotEmpty ? s.host : s.address),
      'allowInsecure': s.allowInsecure,
      if (s.alpn.isNotEmpty)
        'alpn': s.alpn.split(',').map((e) => e.trim()).toList(),
      if (s.fingerprint.isNotEmpty) 'fingerprint': s.fingerprint,
    };
  } else if (s.security == 'reality') {
    out['security'] = 'reality';
    out['realitySettings'] = {
      'serverName': s.sni.isNotEmpty ? s.sni : s.address,
      'fingerprint': s.fingerprint.isEmpty ? 'chrome' : s.fingerprint,
      'publicKey': s.realityPublicKey,
      'shortId': s.realityShortId,
      if (s.realitySpiderX.isNotEmpty) 'spiderX': s.realitySpiderX,
    };
  }
  return out;
}

// --------------------------------------------------------------- logging --

final RegExp _uuidPattern = RegExp(
    r'[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}');
final RegExp _linkPattern =
    RegExp(r'(vmess|vless|trojan|ss)://\S+', caseSensitive: false);

/// Removes anything credential-shaped from a log line before display.
/// Applied to every line from the core and to our own messages.
String scrubSecrets(String line, {Iterable<String> knownSecrets = const []}) {
  var out = line.replaceAll(_linkPattern, '[link hidden]');
  out = out.replaceAll(_uuidPattern, '[uuid hidden]');
  for (final secret in knownSecrets) {
    if (secret.length >= 4) out = out.replaceAll(secret, '[hidden]');
  }
  return out;
}

/// Shadowsocks methods Xray supports (UI dropdown; free text still allowed).
const List<String> kSsMethods = [
  'aes-256-gcm',
  'aes-128-gcm',
  'chacha20-poly1305',
  'xchacha20-poly1305',
  '2022-blake3-aes-256-gcm',
  '2022-blake3-aes-128-gcm',
  '2022-blake3-chacha20-poly1305',
  'none',
];

const List<String> kVmessSecurities = [
  'auto',
  'aes-128-gcm',
  'chacha20-poly1305',
  'none',
  'zero',
];
