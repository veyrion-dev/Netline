/// Netline V2Ray/Xray client screen (SPEC.md: عميل VPN/بروكسي V2Ray).
///
/// The user brings their own server (paste / file / manual entry). There
/// is no bundled server, free list, payload generator or host checker.
/// Servers are stored Keystore-encrypted; logs are scrubbed of anything
/// credential-shaped before display.
///
/// Modes:
/// - browser: Xray opens SOCKS5 on 127.0.0.1:10808 and Dart asks the
///   shield extension (`shieldCommand setProxy`) to route Gecko through
///   it. If the shield does not implement setProxy yet, the screen says
///   so plainly (partial) instead of pretending traffic is tunnelled.
/// - device: Android VpnService TUN fed into Xray for all other apps,
///   plus the same SOCKS route for Netline's own browser (the app itself
///   is excluded from the VPN so the core cannot loop).
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../state.dart';
import '../theme.dart';
import 'common.dart';
import 'vpn_model.dart';

const _serversKey = 'vpn_servers_enc';
const _settingsKey = 'vpn_settings';

/// Local strings (this feature owns vpn_*.dart only; keys are prefixed
/// vpn_ so the coordinator can merge them into feature_strings later).
const Map<String, Map<String, String>> vpnStrings = {
  'vpn_title': {'en': 'VPN / V2Ray proxy', 'ar': 'VPN / بروكسي V2Ray'},
  'vpn_connect': {'en': 'Connect', 'ar': 'اتصال'},
  'vpn_disconnect': {'en': 'Disconnect', 'ar': 'قطع الاتصال'},
  'vpn_connected': {'en': 'Connected', 'ar': 'متصل'},
  'vpn_disconnected': {'en': 'Disconnected', 'ar': 'غير متصل'},
  'vpn_connecting': {'en': 'Connecting…', 'ar': 'جارٍ الاتصال…'},
  'vpn_no_server': {
    'en': 'Add your own server first — paste a link, import a file, or enter it manually. Netline ships with no servers.',
    'ar': 'أضف سيرفرك أولًا — الصق رابطًا أو استورد ملفًا أو أدخله يدويًا. Netline لا يأتي بأي سيرفرات جاهزة.',
  },
  'vpn_mode_browser': {
    'en': 'Browser only (SOCKS)',
    'ar': 'المتصفح فقط (SOCKS)',
  },
  'vpn_mode_browser_sub': {
    'en': 'Xray listens on 127.0.0.1:10808 and Gecko is routed through it.',
    'ar': 'Xray يستمع على 127.0.0.1:10808 ويُوجَّه المتصفح عبره.',
  },
  'vpn_mode_device': {'en': 'Whole device (VPN)', 'ar': 'الجهاز كاملًا (VPN)'},
  'vpn_mode_device_sub': {
    'en': 'Android VPN for all other apps; Netline browser uses the SOCKS route at the same time.',
    'ar': 'VPN أندرويد لكل التطبيقات الأخرى؛ ومتصفح Netline يستخدم مسار SOCKS في الوقت نفسه.',
  },
  'vpn_killswitch': {
    'en': 'Kill switch (browser)',
    'ar': 'مفتاح الإيقاف الطارئ (المتصفح)',
  },
  'vpn_killswitch_sub': {
    'en': 'If the tunnel drops or you disconnect, browser traffic is blocked (dead proxy port) instead of leaking direct. Turn this off to restore direct browsing.',
    'ar': 'إذا سقط النفق أو قطعت الاتصال، تُحجب حركة المتصفح (منفذ بروكسي ميت) بدل التسريب المباشر. أوقفه لاستعادة التصفح المباشر.',
  },
  'vpn_dns': {'en': 'DNS resolver', 'ar': 'خادم DNS'},
  'vpn_dns_custom': {
    'en': 'Custom DNS (IPs or DoH URLs, comma separated)',
    'ar': 'DNS مخصص (عناوين IP أو روابط DoH، مفصولة بفواصل)',
  },
  'vpn_servers': {'en': 'Your servers', 'ar': 'سيرفراتك'},
  'vpn_import_paste': {'en': 'Paste link', 'ar': 'لصق رابط'},
  'vpn_import_file': {'en': 'Import file', 'ar': 'استيراد ملف'},
  'vpn_import_qr': {'en': 'Scan QR', 'ar': 'مسح QR'},
  'vpn_add_manual': {'en': 'Add manually', 'ar': 'إضافة يدوية'},
  'vpn_paste_hint': {
    'en': 'Paste vmess:// vless:// trojan:// or ss:// links (one per line)',
    'ar': 'الصق روابط vmess:// أو vless:// أو trojan:// أو ss:// (رابط في كل سطر)',
  },
  'vpn_imported': {'en': 'Server(s) imported', 'ar': 'تم استيراد السيرفرات'},
  'vpn_import_failed': {
    'en': 'Could not parse that link/file',
    'ar': 'تعذّر تحليل هذا الرابط/الملف',
  },
  'vpn_ping': {'en': 'Ping', 'ar': 'بينج'},
  'vpn_ping_all': {'en': 'Ping all', 'ar': 'بينج للكل'},
  'vpn_ping_failed': {'en': 'unreachable', 'ar': 'لا يرد'},
  'vpn_copy_link': {'en': 'Copy link', 'ar': 'نسخ الرابط'},
  'vpn_delete_confirm': {'en': 'Delete this server?', 'ar': 'حذف هذا السيرفر؟'},
  'vpn_log': {'en': 'Connection log', 'ar': 'سجل الاتصال'},
  'vpn_log_clear': {'en': 'Clear', 'ar': 'مسح'},
  'vpn_log_empty': {'en': 'No log lines yet.', 'ar': 'لا سطور سجل بعد.'},
  'vpn_shield_partial': {
    'en': 'Partial: the Xray core is running, but the shield extension did not accept the setProxy command yet, so Gecko traffic is NOT routed through the tunnel. This needs the shield update described in docs/vpn.md.',
    'ar': 'جزئي: نواة Xray تعمل، لكن إضافة الدرع لم تقبل أمر setProxy بعد، فحركة المتصفح ليست موجَّهة عبر النفق. يحتاج هذا تحديث الدرع الموضّح في docs/vpn.md.',
  },
  'vpn_qr_partial': {
    'en': 'QR import uses the camera on-device; the scanned config is saved encrypted like pasted links.',
    'ar': 'استيراد QR يستخدم الكاميرا على الجهاز؛ ويُحفظ الإعداد الممسوح مشفّرًا مثل الروابط الملصقة.',
  },
  'vpn_ss_plugin_warn': {
    'en': 'This Shadowsocks link carries a SIP002 plugin; Xray does not run ss plugins, so it may not connect.',
    'ar': 'رابط Shadowsocks هذا يحمل إضافة SIP002؛ Xray لا يشغّل إضافات ss، فقد لا يتصل.',
  },
  'vpn_core': {'en': 'Core', 'ar': 'النواة'},
  'vpn_plugin_missing': {
    'en': 'Native VPN plugin is not registered yet (VpnPlugin.register in MainActivity + manifest service + libv2ray.aar in Gradle).',
    'ar': 'إضافة VPN الأصلية غير مسجّلة بعد (VpnPlugin.register في MainActivity + خدمة في manifest + libv2ray.aar في Gradle).',
  },
  'vpn_selected': {'en': 'Selected', 'ar': 'المختار'},
  'vpn_edit_server': {'en': 'Edit server', 'ar': 'تحرير السيرفر'},
  'vpn_new_server': {'en': 'New server', 'ar': 'سيرفر جديد'},
  'vpn_field_name': {'en': 'Name', 'ar': 'الاسم'},
  'vpn_field_address': {
    'en': 'Address (host or IP)',
    'ar': 'العنوان (نطاق أو IP)',
  },
  'vpn_field_port': {'en': 'Port', 'ar': 'المنفذ'},
  'vpn_field_uuid': {'en': 'UUID', 'ar': 'UUID'},
  'vpn_field_password': {'en': 'Password', 'ar': 'كلمة السر'},
  'vpn_field_protocol': {'en': 'Protocol', 'ar': 'البروتوكول'},
  'vpn_field_network': {'en': 'Transport', 'ar': 'النقل'},
  'vpn_field_path': {'en': 'Path', 'ar': 'المسار'},
  'vpn_field_host': {'en': 'Host header', 'ar': 'ترويسة Host'},
  'vpn_field_service': {'en': 'gRPC service name', 'ar': 'اسم خدمة gRPC'},
  'vpn_field_security': {'en': 'Security', 'ar': 'الأمان'},
  'vpn_field_sni': {'en': 'SNI (server name)', 'ar': 'SNI (اسم السيرفر)'},
  'vpn_field_allow_insecure': {
    'en': 'Allow insecure TLS (skip certificate check)',
    'ar': 'السماح بـ TLS غير آمن (تخطي فحص الشهادة)',
  },
  'vpn_field_alpn': {
    'en': 'ALPN (comma separated)',
    'ar': 'ALPN (مفصولة بفواصل)',
  },
  'vpn_field_fingerprint': {
    'en': 'TLS fingerprint (uTLS)',
    'ar': 'بصمة TLS (uTLS)',
  },
  'vpn_field_flow': {'en': 'Flow', 'ar': 'Flow'},
  'vpn_field_alter_id': {'en': 'AlterId', 'ar': 'AlterId'},
  'vpn_field_encryption': {'en': 'Encryption', 'ar': 'التشفير'},
  'vpn_field_ss_method': {
    'en': 'Shadowsocks method',
    'ar': 'طريقة تشفير Shadowsocks',
  },
  'vpn_field_reality_key': {
    'en': 'REALITY public key',
    'ar': 'مفتاح REALITY العام',
  },
  'vpn_field_reality_sid': {
    'en': 'REALITY short ID',
    'ar': 'معرّف REALITY القصير',
  },
  'vpn_field_reality_spx': {'en': 'REALITY spiderX', 'ar': 'REALITY spiderX'},
  'vpn_field_header_type': {'en': 'TCP header type', 'ar': 'نوع ترويسة TCP'},
  'vpn_invalid': {
    'en': 'Check the fields: address, port 1–65535 and UUID/password are required.',
    'ar': 'تحقق من الحقول: العنوان والمنفذ 1–65535 وUUID/كلمة السر مطلوبة.',
  },
  'vpn_saved_encrypted': {
    'en':
        'Servers are stored encrypted (Android Keystore) on this device only.',
    'ar': 'السيرفرات محفوظة مشفّرة (Android Keystore) على هذا الجهاز فقط.',
  },
};

String vt(BrowserState state, String key) {
  final entry = vpnStrings[key];
  if (entry != null) return entry[state.lang] ?? entry['en'] ?? key;
  return tr(state, key);
}

/// Thin client over the `netline/vpn` channels (see VpnPlugin.kt).
class VpnChannel {
  static const MethodChannel _methods = MethodChannel('netline/vpn');
  static const EventChannel _events = EventChannel('netline/vpn_events');

  Stream<Map<String, dynamic>> get events =>
      _events.receiveBroadcastStream().map(
        (e) => e is Map
            ? e.map((k, v) => MapEntry(k.toString(), v))
            : <String, dynamic>{},
      );

  Future<Map<String, dynamic>> start(String configJson, VpnMode mode) async {
    final r = await _methods.invokeMethod<Map<dynamic, dynamic>>('start', {
      'configJson': configJson,
      'mode': mode.name,
    });
    return r?.map((k, v) => MapEntry(k.toString(), v)) ?? {};
  }

  Future<Map<String, dynamic>> stop() async {
    final r = await _methods.invokeMethod<Map<dynamic, dynamic>>('stop');
    return r?.map((k, v) => MapEntry(k.toString(), v)) ?? {};
  }

  Future<Map<String, dynamic>> status() async {
    final r = await _methods.invokeMethod<Map<dynamic, dynamic>>('status');
    return r?.map((k, v) => MapEntry(k.toString(), v)) ?? {};
  }

  /// Real TCP connect timing to host:port (direct, not via tunnel).
  Future<int> ping(String host, int port) async {
    final r = await _methods.invokeMethod<Map<dynamic, dynamic>>('ping', {
      'host': host,
      'port': port,
    });
    return (r?['ms'] as num?)?.toInt() ?? -1;
  }
}

class VpnScreen extends StatefulWidget {
  const VpnScreen({super.key, required this.state});
  final BrowserState state;

  @override
  State<VpnScreen> createState() => _VpnScreenState();
}

class _VpnScreenState extends State<VpnScreen> {
  BrowserState get state => widget.state;
  final VpnChannel _channel = VpnChannel();

  List<VpnServer> _servers = [];
  String? _selectedId;
  VpnMode _mode = VpnMode.browser;
  bool _killSwitch = false;
  String _dnsId = 'cloudflare';
  String _customDns = '';

  bool _loading = true;
  bool _busy = false;
  bool _running = false;
  bool _shieldOk = true; // false => browser routing partial (see banner)
  bool _pluginMissing = false;
  String _coreVersion = '';
  final Map<String, String> _pingResults = {};
  final List<String> _log = [];
  StreamSubscription<Map<String, dynamic>>? _eventSub;
  final TextEditingController _customDnsCtrl = TextEditingController();

  VpnServer? get _selected =>
      _servers.where((s) => s.id == _selectedId).firstOrNull ??
      (_servers.isEmpty ? null : _servers.first);

  List<String> get _dnsServers {
    if (_dnsId == 'custom') {
      return _customDns
          .split(',')
          .map((e) => e.trim())
          .where((e) => e.isNotEmpty)
          .toList();
    }
    return kDnsChoices
        .firstWhere((d) => d.id == _dnsId, orElse: () => kDnsChoices.first)
        .servers;
  }

  @override
  void initState() {
    super.initState();
    _eventSub = _channel.events.listen(_onEvent, onError: (_) {});
    _load();
  }

  @override
  void dispose() {
    _eventSub?.cancel();
    _customDnsCtrl.dispose();
    super.dispose();
  }

  void _addLog(String line) {
    final secrets = _servers.map((s) => s.credential);
    final clean = scrubSecrets(line, knownSecrets: secrets);
    if (!mounted) return;
    setState(() {
      _log.add(clean);
      if (_log.length > 200) _log.removeRange(0, _log.length - 200);
    });
  }

  void _onEvent(Map<String, dynamic> e) {
    final type = e['type']?.toString() ?? '';
    final message = e['message']?.toString() ?? '';
    switch (type) {
      case 'log':
        if (message.isNotEmpty) _addLog(message);
      case 'error':
        if (message.isNotEmpty) _addLog('ERROR: $message');
      case 'status':
        final running = e['running'] == true;
        final wasRunning = _running;
        if (mounted) setState(() => _running = running);
        if (message.isNotEmpty && message != 'listener attached') {
          _addLog(message);
        }
        // Tunnel fell (revoke / core death / notification stop) while the
        // kill switch is armed: fail the browser closed, never direct.
        if (wasRunning && !running && _killSwitch && !_busy) {
          unawaited(_applyShieldBlock());
        }
    }
  }

  Future<void> _load() async {
    // Settings (non-sensitive).
    final settings = state.store.getJson(_settingsKey);
    if (settings is Map) {
      _mode = settings['mode'] == 'device' ? VpnMode.device : VpnMode.browser;
      _killSwitch = settings['killSwitch'] == true;
      _dnsId = settings['dnsId']?.toString() ?? 'cloudflare';
      _customDns = settings['customDns']?.toString() ?? '';
      _selectedId = settings['selectedId']?.toString();
    }
    _customDnsCtrl.text = _customDns;
    // Servers (Keystore-encrypted at rest).
    try {
      final cipher = state.store.getString(_serversKey);
      if (cipher != null && cipher.isNotEmpty) {
        final plain = await state.engine.keystoreDecrypt(cipher);
        final decoded = jsonDecode(plain);
        if (decoded is List) {
          _servers = decoded
              .whereType<Map>()
              .map(
                (m) => VpnServer.fromJson(
                  m.map((k, v) => MapEntry(k.toString(), v)),
                ),
              )
              .toList();
        }
      }
    } catch (e) {
      _addLog('could not decrypt saved servers: $e');
    }
    if (_selectedId == null && _servers.isNotEmpty) {
      _selectedId = _servers.first.id;
    }
    // Native status.
    try {
      final status = await _channel.status();
      _running = status['running'] == true;
      _coreVersion = status['coreVersion']?.toString() ?? '';
      if (status['mode'] == 'device') _mode = VpnMode.device;
    } on MissingPluginException {
      _pluginMissing = true;
    } catch (e) {
      _addLog('status failed: $e');
    }
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _saveSettings() async {
    await state.store.setJson(_settingsKey, {
      'mode': _mode.name,
      'killSwitch': _killSwitch,
      'dnsId': _dnsId,
      'customDns': _customDns,
      'selectedId': _selectedId,
    });
  }

  Future<void> _saveServers() async {
    final plain = jsonEncode(_servers.map((s) => s.toJson()).toList());
    final cipher = await state.engine.keystoreEncrypt(plain);
    await state.store.setString(_serversKey, cipher);
  }

  // ---------------------------------------------------------- shield proxy

  /// Asks the shield extension to route Gecko through the local SOCKS.
  /// Returns false when the shield does not implement setProxy yet —
  /// the UI then labels browser routing as partial, honestly.
  Future<bool> _applyShieldProxy({
    required bool enabled,
    required int port,
  }) async {
    try {
      final result = await state.engine.shieldCommand('setProxy', {
        'enabled': enabled,
        'host': kSocksHost,
        'port': port,
        'proxyDNS': true,
      });
      if (result is Map && result['ok'] == false) return false;
      return true;
    } catch (e) {
      _addLog('shield setProxy not accepted: $e');
      return false;
    }
  }

  Future<void> _applyShieldBlock() async {
    final ok = await _applyShieldProxy(enabled: true, port: kKillSwitchPort);
    _addLog(
      ok
          ? 'kill switch: browser traffic blocked (dead proxy port $kKillSwitchPort)'
          : 'kill switch could not block browser traffic (shield setProxy missing)',
    );
    if (mounted) setState(() => _shieldOk = ok);
  }

  // -------------------------------------------------------------- connect

  Future<void> _connect() async {
    final server = _selected;
    if (server == null) {
      state.toast(vt(state, 'vpn_no_server'));
      return;
    }
    final errors = server.validate();
    if (errors.isNotEmpty) {
      state.toast(vt(state, 'vpn_invalid'));
      return;
    }
    if (server.ssPlugin.isNotEmpty) {
      _addLog(vt(state, 'vpn_ss_plugin_warn'));
    }
    setState(() => _busy = true);
    try {
      final config = buildXrayConfig(
        server,
        mode: _mode,
        dnsServers: _dnsServers,
      );
      _addLog(
        'connecting to ${server.displayName} (${server.protocol.label}, ${_mode.name} mode)',
      );
      final status = await _channel.start(jsonEncode(config), _mode);
      _running = status['running'] == true;
      _coreVersion = status['coreVersion']?.toString() ?? _coreVersion;
      _pluginMissing = false;
      // Both modes route the browser through SOCKS (device mode excludes
      // Netline itself from the TUN to prevent core socket loops).
      final shieldOk = await _applyShieldProxy(enabled: true, port: kSocksPort);
      _shieldOk = shieldOk;
      _addLog(
        shieldOk
            ? 'browser routed via SOCKS $kSocksHost:$kSocksPort'
            : 'browser NOT routed yet: shield setProxy missing (partial)',
      );
      if (_running) state.toast(vt(state, 'vpn_connected'));
    } on MissingPluginException {
      _pluginMissing = true;
      _addLog(vt(state, 'vpn_plugin_missing'));
      state.toast(vt(state, 'vpn_plugin_missing'));
    } on PlatformException catch (e) {
      _addLog('connect failed: ${e.message ?? e.code}');
      state.toast('${vt(state, 'failed')}: ${e.message ?? e.code}');
      if (_killSwitch) await _applyShieldBlock();
    } catch (e) {
      _addLog('connect failed: $e');
      if (_killSwitch) await _applyShieldBlock();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _disconnect() async {
    setState(() => _busy = true);
    try {
      await _channel.stop();
    } catch (e) {
      _addLog('stop failed: $e');
    }
    _running = false;
    if (_killSwitch) {
      await _applyShieldBlock();
    } else {
      final ok = await _applyShieldProxy(enabled: false, port: kSocksPort);
      _shieldOk = ok;
      _addLog('browser proxy off (direct)');
    }
    if (mounted) setState(() => _busy = false);
  }

  // ----------------------------------------------------------------- ping

  Future<void> _ping(VpnServer server) async {
    setState(() => _pingResults[server.id] = '…');
    try {
      final ms = await _channel.ping(server.address, server.port);
      if (mounted) {
        setState(
          () => _pingResults[server.id] = ms >= 0
              ? '$ms ms'
              : vt(state, 'vpn_ping_failed'),
        );
      }
    } catch (_) {
      if (mounted) {
        setState(() => _pingResults[server.id] = vt(state, 'vpn_ping_failed'));
      }
    }
  }

  Future<void> _pingAll() async {
    for (final server in _servers) {
      await _ping(server);
    }
  }

  // --------------------------------------------------------------- import

  Future<void> _importText(String text) async {
    try {
      final parsed = parseShareLinks(text);
      setState(() {
        _servers = [..._servers, ...parsed];
        _selectedId ??= parsed.first.id;
      });
      await _saveServers();
      await _saveSettings();
      state.toast('${vt(state, 'vpn_imported')}: ${parsed.length}');
      _addLog('imported ${parsed.length} server(s)');
    } catch (e) {
      state.toast(vt(state, 'vpn_import_failed'));
      _addLog('import failed: $e');
    }
  }

  Future<void> _importPaste() async {
    final ctrl = TextEditingController();
    final clipboard = await Clipboard.getData(Clipboard.kTextPlain);
    if (clipboard?.text != null &&
        RegExp(r'(vmess|vless|trojan|ss)://').hasMatch(clipboard!.text!)) {
      ctrl.text = clipboard.text!;
    }
    if (!mounted) return;
    final ok = await showGlassSheet<bool>(
      context,
      (sheetContext) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            vt(state, 'vpn_import_paste'),
            style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: ctrl,
            minLines: 3,
            maxLines: 6,
            decoration: InputDecoration(
              hintText: vt(state, 'vpn_paste_hint'),
              filled: true,
              fillColor: NLColors.fieldFill(sheetContext),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide.none,
              ),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            vt(state, 'vpn_qr_partial'),
            style: TextStyle(
              fontSize: 13,
              color: NLColors.secondaryLabel(sheetContext),
            ),
          ),
          const SizedBox(height: 16),
          FeatureButton(
            label: tr(state, 'add'),
            icon: Icons.download_outlined,
            onPressed: () => Navigator.of(sheetContext).pop(true),
          ),
        ],
      ),
    );
    if (ok == true && ctrl.text.trim().isNotEmpty) {
      await _importText(ctrl.text);
    }
    ctrl.dispose();
  }

  Future<void> _importQr() async {
    try {
      final text = await state.engine.scanQr();
      if (text == null || text.trim().isEmpty) return;
      await _importText(text);
    } catch (e) {
      state.toast(vt(state, 'vpn_import_failed'));
      _addLog('QR import failed');
    }
  }

  Future<void> _importFile() async {
    try {
      final path = await state.engine.pickFile(mime: '*/*');
      if (path == null) return;
      final text = await File(path).readAsString();
      await _importText(text);
    } catch (e) {
      state.toast(vt(state, 'vpn_import_failed'));
      _addLog('file import failed: $e');
    }
  }

  Future<void> _editServer({VpnServer? existing}) async {
    final result = await Navigator.of(context).push<VpnServer>(
      SpringPage(
        builder: (_) => _VpnServerEditor(
          state: state,
          initial:
              existing?.copy() ??
              VpnServer(
                id: 'srv-${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}',
              ),
          isNew: existing == null,
        ),
      ),
    );
    if (result == null) return;
    setState(() {
      final idx = _servers.indexWhere((s) => s.id == result.id);
      if (idx >= 0) {
        _servers[idx] = result;
      } else {
        _servers = [..._servers, result];
      }
      _selectedId = result.id;
    });
    await _saveServers();
    await _saveSettings();
  }

  Future<void> _deleteServer(VpnServer server) async {
    final ok = await confirmDialog(
      context,
      state,
      '${vt(state, 'vpn_delete_confirm')}\n${server.displayName}',
    );
    if (!ok) return;
    setState(() {
      _servers = _servers.where((s) => s.id != server.id).toList();
      if (_selectedId == server.id) {
        _selectedId = _servers.isEmpty ? null : _servers.first.id;
      }
    });
    await _saveServers();
    await _saveSettings();
  }

  // ------------------------------------------------------------------- UI

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: state.rtl ? TextDirection.rtl : TextDirection.ltr,
      child: Scaffold(
        appBar: AppBar(title: Text(vt(state, 'vpn_title'))),
        body: SafeArea(
          child: _loading
              ? const Center(child: CupertinoActivityIndicator())
              : ListView(
                  physics: const BouncingScrollPhysics(),
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
                  children: [
                    _statusCard(context),
                    if (_pluginMissing) ...[
                      const SizedBox(height: 12),
                      _noticeCard(
                        context,
                        vt(state, 'vpn_plugin_missing'),
                        NLColors.red(context),
                      ),
                    ],
                    if (_running && !_shieldOk) ...[
                      const SizedBox(height: 12),
                      _noticeCard(
                        context,
                        vt(state, 'vpn_shield_partial'),
                        NLColors.orange,
                      ),
                    ],
                    SectionTitle(vt(state, 'settings')),
                    _settingsGroup(context),
                    SectionTitle(
                      vt(state, 'vpn_servers'),
                      trailing: _servers.isEmpty
                          ? null
                          : Pressable(
                              onTap: _pingAll,
                              child: Text(
                                vt(state, 'vpn_ping_all'),
                                style: TextStyle(
                                  color: NLColors.accent(context),
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                    ),
                    _importRow(context),
                    const SizedBox(height: 12),
                    if (_servers.isEmpty)
                      GlassCard(child: Text(vt(state, 'vpn_no_server')))
                    else
                      ..._servers.map(
                        (s) => Padding(
                          padding: const EdgeInsets.only(bottom: 10),
                          child: _serverCard(context, s),
                        ),
                      ),
                    SectionTitle(
                      vt(state, 'vpn_log'),
                      trailing: Pressable(
                        onTap: () => setState(_log.clear),
                        child: Text(
                          vt(state, 'vpn_log_clear'),
                          style: TextStyle(
                            color: NLColors.accent(context),
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
                    _logCard(context),
                    const SizedBox(height: 16),
                    Text(
                      '${vt(state, 'vpn_saved_encrypted')}\n${vt(state, 'vpn_qr_partial')}',
                      style: TextStyle(
                        fontSize: 13,
                        height: 1.5,
                        color: NLColors.secondaryLabel(context),
                      ),
                    ),
                  ],
                ),
        ),
      ),
    );
  }

  Widget _noticeCard(BuildContext context, String text, Color color) {
    return GlassCard(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            CupertinoIcons.exclamationmark_triangle_fill,
            color: color,
            size: 20,
          ),
          const SizedBox(width: 10),
          Expanded(child: Text(text, style: const TextStyle(height: 1.45))),
        ],
      ),
    );
  }

  Widget _statusCard(BuildContext context) {
    final accent = NLColors.accent(context);
    final connected = _running;
    return GlassCard(
      padding: const EdgeInsets.symmetric(vertical: 22, horizontal: 16),
      child: Column(
        children: [
          Pressable(
            onTap: _busy ? null : (connected ? _disconnect : _connect),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 350),
              curve: Curves.easeOutBack,
              width: 124,
              height: 124,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: connected
                      ? [accent, NLColors.teal]
                      : [
                          NLColors.secondaryLabel(context)
                              .withValues(alpha: 0.35),
                          NLColors.secondaryLabel(context)
                              .withValues(alpha: 0.18),
                        ],
                ),
                boxShadow: [
                  BoxShadow(
                    color: (connected ? accent : Colors.black).withValues(
                      alpha: connected ? 0.45 : 0.15,
                    ),
                    blurRadius: 28,
                    offset: const Offset(0, 10),
                  ),
                ],
              ),
              child: _busy
                  ? const Center(
                      child: CupertinoActivityIndicator(
                        color: Colors.white,
                        radius: 16,
                      ),
                    )
                  : Icon(
                      CupertinoIcons.power,
                      size: 52,
                      color: connected ? Colors.white : NLColors.label(context),
                    ),
            ),
          ),
          const SizedBox(height: 14),
          Text(
            _busy
                ? vt(state, 'vpn_connecting')
                : connected
                ? vt(state, 'vpn_connected')
                : vt(state, 'vpn_disconnected'),
            style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 4),
          Text(
            _selected == null
                ? vt(state, 'vpn_no_server')
                : '${_selected!.displayName} · ${_selected!.protocol.label} · '
                      '${_mode == VpnMode.device ? vt(state, 'vpn_mode_device') : vt(state, 'vpn_mode_browser')}',
            textAlign: TextAlign.center,
            style: TextStyle(color: NLColors.secondaryLabel(context)),
          ),
          if (_coreVersion.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              '${vt(state, 'vpn_core')}: $_coreVersion',
              style: TextStyle(
                fontSize: 12,
                color: NLColors.secondaryLabel(context),
              ),
            ),
          ],
          const SizedBox(height: 16),
          SizedBox(
            width: double.infinity,
            child: FeatureButton(
              label: connected
                  ? vt(state, 'vpn_disconnect')
                  : vt(state, 'vpn_connect'),
              icon: connected ? Icons.power_off : Icons.power,
              filled: !connected,
              onPressed: _busy ? null : (connected ? _disconnect : _connect),
            ),
          ),
        ],
      ),
    );
  }

  Widget _settingsGroup(BuildContext context) {
    return SettingGroup(
      children: [
        SettingRow(
          title: vt(state, 'vpn_mode_browser'),
          subtitle: vt(state, 'vpn_mode_browser_sub'),
          icon: CupertinoIcons.globe,
          trailing: _mode == VpnMode.browser
              ? Icon(
                  CupertinoIcons.check_mark_circled_solid,
                  color: NLColors.accent(context),
                )
              : null,
          onTap: _running
              ? null
              : () async {
                  setState(() => _mode = VpnMode.browser);
                  await _saveSettings();
                },
        ),
        SettingRow(
          title: vt(state, 'vpn_mode_device'),
          subtitle: vt(state, 'vpn_mode_device_sub'),
          icon: CupertinoIcons.shield_fill,
          iconColor: NLColors.orange,
          trailing: _mode == VpnMode.device
              ? Icon(
                  CupertinoIcons.check_mark_circled_solid,
                  color: NLColors.accent(context),
                )
              : null,
          onTap: _running
              ? null
              : () async {
                  setState(() => _mode = VpnMode.device);
                  await _saveSettings();
                },
        ),
        SettingRow(
          title: vt(state, 'vpn_killswitch'),
          subtitle: vt(state, 'vpn_killswitch_sub'),
          icon: CupertinoIcons.hand_raised_fill,
          iconColor: NLColors.red(context),
          trailing: IOSSwitch(
            value: _killSwitch,
            onChanged: (value) async {
              setState(() => _killSwitch = value);
              await _saveSettings();
              if (!value && !_running) {
                // Release a kill-switch block so browsing works again.
                final ok = await _applyShieldProxy(
                  enabled: false,
                  port: kSocksPort,
                );
                if (mounted) setState(() => _shieldOk = ok);
                _addLog('kill switch off: browser direct');
              } else if (value) {
                _addLog('kill switch armed');
              }
            },
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 6),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                vt(state, 'vpn_dns'),
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                ),
              ),
              DropdownButton<String>(
                value: _dnsId,
                isExpanded: true,
                items: kDnsChoices
                    .map(
                      (d) => DropdownMenuItem(
                        value: d.id,
                        child: Text(
                          d.id == 'custom'
                              ? vt(state, 'vpn_dns_custom')
                              : d.label,
                        ),
                      ),
                    )
                    .toList(),
                onChanged: (value) async {
                  if (value == null) return;
                  setState(() => _dnsId = value);
                  await _saveSettings();
                },
              ),
              if (_dnsId == 'custom')
                TextField(
                  controller: _customDnsCtrl,
                  decoration: InputDecoration(
                    hintText: '1.1.1.1, https://…/dns-query',
                    filled: true,
                    fillColor: NLColors.fieldFill(context),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: BorderSide.none,
                    ),
                  ),
                  onChanged: (value) async {
                    _customDns = value;
                    await _saveSettings();
                  },
                ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _importRow(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: FeatureButton(
            label: vt(state, 'vpn_import_paste'),
            icon: Icons.content_paste,
            onPressed: _importPaste,
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: FeatureButton(
            label: vt(state, 'vpn_import_file'),
            icon: Icons.folder_open_outlined,
            filled: false,
            onPressed: _importFile,
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: FeatureButton(
            label: vt(state, 'vpn_import_qr'),
            icon: Icons.qr_code_scanner,
            filled: false,
            onPressed: _importQr,
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: FeatureButton(
            label: vt(state, 'vpn_add_manual'),
            icon: Icons.add,
            filled: false,
            onPressed: () => _editServer(),
          ),
        ),
      ],
    );
  }

  Widget _serverCard(BuildContext context, VpnServer server) {
    final selected = _selected?.id == server.id;
    final ping = _pingResults[server.id];
    return GlassCard(
      onTap: () async {
        setState(() => _selectedId = server.id);
        await _saveSettings();
      },
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(
                selected
                    ? CupertinoIcons.check_mark_circled_solid
                    : CupertinoIcons.circle,
                color: selected
                    ? NLColors.accent(context)
                    : NLColors.secondaryLabel(context),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      server.displayName,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    Text(
                      '${server.protocol.label} · ${server.address}:${server.port} · '
                      '${server.network}${server.tlsEnabled ? ' · ${server.security.toUpperCase()}' : ''}'
                      '${selected ? ' · ${vt(state, 'vpn_selected')}' : ''}',
                      style: TextStyle(
                        fontSize: 13,
                        color: NLColors.secondaryLabel(context),
                      ),
                    ),
                  ],
                ),
              ),
              if (ping != null)
                Text(
                  ping,
                  style: TextStyle(
                    fontWeight: FontWeight.w600,
                    color: ping.contains('ms')
                        ? NLColors.green(context)
                        : NLColors.red(context),
                  ),
                ),
            ],
          ),
          if (server.ssPlugin.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              vt(state, 'vpn_ss_plugin_warn'),
              style: TextStyle(fontSize: 12.5, color: NLColors.orange),
            ),
          ],
          const SizedBox(height: 10),
          Row(
            children: [
              _smallAction(
                context,
                Icons.speed,
                vt(state, 'vpn_ping'),
                () => _ping(server),
              ),
              _smallAction(
                context,
                Icons.edit_outlined,
                tr(state, 'edit'),
                () => _editServer(existing: server),
              ),
              _smallAction(
                context,
                Icons.copy_outlined,
                vt(state, 'vpn_copy_link'),
                () async {
                  await Clipboard.setData(
                    ClipboardData(text: buildShareLink(server)),
                  );
                  state.toast(tr(state, 'copied'));
                },
              ),
              _smallAction(
                context,
                Icons.delete_outline,
                tr(state, 'delete'),
                () => _deleteServer(server),
                destructive: true,
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _smallAction(
    BuildContext context,
    IconData icon,
    String label,
    VoidCallback onTap, {
    bool destructive = false,
  }) {
    final color = destructive
        ? NLColors.red(context)
        : NLColors.accent(context);
    return Expanded(
      child: Pressable(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 17, color: color),
              const SizedBox(width: 5),
              Flexible(
                child: Text(
                  label,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: color,
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _logCard(BuildContext context) {
    return GlassCard(
      child: _log.isEmpty
          ? Text(
              vt(state, 'vpn_log_empty'),
              style: TextStyle(color: NLColors.secondaryLabel(context)),
            )
          : ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 260),
              child: ListView.builder(
                physics: const BouncingScrollPhysics(),
                shrinkWrap: true,
                reverse: true,
                itemCount: _log.length,
                itemBuilder: (_, i) {
                  final line = _log[_log.length - 1 - i];
                  return Padding(
                    padding: const EdgeInsets.symmetric(vertical: 2),
                    child: Text(
                      line,
                      style: const TextStyle(
                        fontSize: 12.5,
                        fontFamily: 'monospace',
                        height: 1.35,
                      ),
                    ),
                  );
                },
              ),
            ),
    );
  }
}

/// Full manual editor: every field of [VpnServer] is editable.
class _VpnServerEditor extends StatefulWidget {
  const _VpnServerEditor({
    required this.state,
    required this.initial,
    required this.isNew,
  });
  final BrowserState state;
  final VpnServer initial;
  final bool isNew;

  @override
  State<_VpnServerEditor> createState() => _VpnServerEditorState();
}

class _VpnServerEditorState extends State<_VpnServerEditor> {
  BrowserState get state => widget.state;
  late final VpnServer _s = widget.initial;

  late final _name = TextEditingController(text: _s.name);
  late final _address = TextEditingController(text: _s.address);
  late final _port = TextEditingController(text: '${_s.port}');
  late final _credential = TextEditingController(text: _s.credential);
  late final _path = TextEditingController(text: _s.path);
  late final _host = TextEditingController(text: _s.host);
  late final _serviceName = TextEditingController(text: _s.serviceName);
  late final _sni = TextEditingController(text: _s.sni);
  late final _alpn = TextEditingController(text: _s.alpn);
  late final _fingerprint = TextEditingController(text: _s.fingerprint);
  late final _flow = TextEditingController(text: _s.flow);
  late final _alterId = TextEditingController(text: '${_s.alterId}');
  late final _realityKey = TextEditingController(text: _s.realityPublicKey);
  late final _realitySid = TextEditingController(text: _s.realityShortId);
  late final _realitySpx = TextEditingController(text: _s.realitySpiderX);
  late final _ssMethod = TextEditingController(text: _s.ssMethod);
  bool _showCredential = false;

  @override
  void dispose() {
    for (final c in [
      _name,
      _address,
      _port,
      _credential,
      _path,
      _host,
      _serviceName,
      _sni,
      _alpn,
      _fingerprint,
      _flow,
      _alterId,
      _realityKey,
      _realitySid,
      _realitySpx,
      _ssMethod,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  void _save() {
    _s
      ..name = _name.text.trim()
      ..address = _address.text.trim()
      ..port = int.tryParse(_port.text.trim()) ?? 0
      ..credential = _credential.text.trim()
      ..path = _path.text.trim()
      ..host = _host.text.trim()
      ..serviceName = _serviceName.text.trim()
      ..sni = _sni.text.trim()
      ..alpn = _alpn.text.trim()
      ..fingerprint = _fingerprint.text.trim()
      ..flow = _flow.text.trim()
      ..alterId = int.tryParse(_alterId.text.trim()) ?? 0
      ..realityPublicKey = _realityKey.text.trim()
      ..realityShortId = _realitySid.text.trim()
      ..realitySpiderX = _realitySpx.text.trim()
      ..ssMethod = _ssMethod.text.trim();
    if (_s.validate().isNotEmpty) {
      state.toast(vt(state, 'vpn_invalid'));
      return;
    }
    Navigator.of(context).pop(_s);
  }

  Widget _field(
    TextEditingController controller,
    String label, {
    TextInputType? keyboard,
    bool obscure = false,
    Widget? suffix,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: TextField(
        controller: controller,
        keyboardType: keyboard,
        obscureText: obscure,
        autocorrect: false,
        enableSuggestions: false,
        decoration: InputDecoration(
          labelText: label,
          filled: true,
          fillColor: NLColors.fieldFill(context),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: BorderSide.none,
          ),
          suffixIcon: suffix,
        ),
      ),
    );
  }

  Widget _dropdown<T>(
    String label,
    T value,
    List<(T, String)> items,
    ValueChanged<T> onChanged,
  ) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: InputDecorator(
        decoration: InputDecoration(
          labelText: label,
          filled: true,
          fillColor: NLColors.fieldFill(context),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: BorderSide.none,
          ),
        ),
        child: DropdownButtonHideUnderline(
          child: DropdownButton<T>(
            value: value,
            isExpanded: true,
            isDense: true,
            items: items
                .map((e) => DropdownMenuItem(value: e.$1, child: Text(e.$2)))
                .toList(),
            onChanged: (v) {
              if (v != null) onChanged(v);
            },
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isUuid =
        _s.protocol == VpnProtocol.vmess || _s.protocol == VpnProtocol.vless;
    return Directionality(
      textDirection: state.rtl ? TextDirection.rtl : TextDirection.ltr,
      child: Scaffold(
        appBar: AppBar(
          title: Text(
            vt(state, widget.isNew ? 'vpn_new_server' : 'vpn_edit_server'),
          ),
          actions: [
            Pressable(
              onTap: _save,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Center(
                  child: Text(
                    tr(state, 'save'),
                    style: TextStyle(
                      color: NLColors.accent(context),
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
        body: SafeArea(
          child: ListView(
            physics: const BouncingScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
            children: [
              _dropdown<VpnProtocol>(
                vt(state, 'vpn_field_protocol'),
                _s.protocol,
                VpnProtocol.values.map((p) => (p, p.label)).toList(),
                (v) => setState(() {
                  _s.protocol = v;
                  if (v == VpnProtocol.trojan && _s.security == 'none') {
                    _s.security = 'tls';
                  }
                  if (v == VpnProtocol.vless &&
                      !['none', ''].contains(_s.encryption)) {
                    _s.encryption = 'none';
                  }
                  if (v == VpnProtocol.vmess &&
                      !kVmessSecurities.contains(_s.encryption)) {
                    _s.encryption = 'auto';
                  }
                }),
              ),
              _field(_name, vt(state, 'vpn_field_name')),
              _field(_address, vt(state, 'vpn_field_address')),
              _field(
                _port,
                vt(state, 'vpn_field_port'),
                keyboard: TextInputType.number,
              ),
              _field(
                _credential,
                vt(state, isUuid ? 'vpn_field_uuid' : 'vpn_field_password'),
                obscure: !_showCredential,
                suffix: IconButton(
                  icon: Icon(
                    _showCredential
                        ? Icons.visibility_off_outlined
                        : Icons.visibility_outlined,
                  ),
                  onPressed: () =>
                      setState(() => _showCredential = !_showCredential),
                ),
              ),
              if (_s.protocol == VpnProtocol.shadowsocks) ...[
                _dropdown<String>(
                  vt(state, 'vpn_field_ss_method'),
                  kSsMethods.contains(_ssMethod.text)
                      ? _ssMethod.text
                      : kSsMethods.first,
                  kSsMethods.map((m) => (m, m)).toList(),
                  (v) => setState(() => _ssMethod.text = v),
                ),
                _field(_ssMethod, vt(state, 'vpn_field_ss_method')),
              ],
              if (_s.protocol == VpnProtocol.vmess) ...[
                _field(
                  _alterId,
                  vt(state, 'vpn_field_alter_id'),
                  keyboard: TextInputType.number,
                ),
                _dropdown<String>(
                  vt(state, 'vpn_field_encryption'),
                  kVmessSecurities.contains(_s.encryption)
                      ? _s.encryption
                      : 'auto',
                  kVmessSecurities.map((m) => (m, m)).toList(),
                  (v) => setState(() => _s.encryption = v),
                ),
              ],
              if (_s.protocol == VpnProtocol.vless)
                _field(_flow, vt(state, 'vpn_field_flow')),
              if (_s.protocol != VpnProtocol.shadowsocks) ...[
                _dropdown<String>(
                  vt(state, 'vpn_field_network'),
                  _s.network,
                  const [('tcp', 'TCP'), ('ws', 'WebSocket'), ('grpc', 'gRPC')],
                  (v) => setState(() => _s.network = v),
                ),
                if (_s.network == 'ws') ...[
                  _field(_path, vt(state, 'vpn_field_path')),
                  _field(_host, vt(state, 'vpn_field_host')),
                ],
                if (_s.network == 'grpc')
                  _field(_serviceName, vt(state, 'vpn_field_service')),
                if (_s.network == 'tcp') ...[
                  _dropdown<String>(
                    vt(state, 'vpn_field_header_type'),
                    _s.headerType,
                    const [('none', 'none'), ('http', 'http')],
                    (v) => setState(() => _s.headerType = v),
                  ),
                  if (_s.headerType == 'http') ...[
                    _field(_path, vt(state, 'vpn_field_path')),
                    _field(_host, vt(state, 'vpn_field_host')),
                  ],
                ],
                _dropdown<String>(
                  vt(state, 'vpn_field_security'),
                  _s.security,
                  const [
                    ('none', 'none'),
                    ('tls', 'TLS'),
                    ('reality', 'REALITY'),
                  ],
                  (v) => setState(() => _s.security = v),
                ),
                if (_s.security != 'none') ...[
                  _field(_sni, vt(state, 'vpn_field_sni')),
                  _field(_fingerprint, vt(state, 'vpn_field_fingerprint')),
                ],
                if (_s.security == 'tls') ...[
                  _field(_alpn, vt(state, 'vpn_field_alpn')),
                  SettingGroup(
                    children: [
                      SettingRow(
                        title: vt(state, 'vpn_field_allow_insecure'),
                        icon: CupertinoIcons.lock_open_fill,
                        iconColor: NLColors.orange,
                        trailing: IOSSwitch(
                          value: _s.allowInsecure,
                          onChanged: (v) =>
                              setState(() => _s.allowInsecure = v),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                ],
                if (_s.security == 'reality') ...[
                  _field(_realityKey, vt(state, 'vpn_field_reality_key')),
                  _field(_realitySid, vt(state, 'vpn_field_reality_sid')),
                  _field(_realitySpx, vt(state, 'vpn_field_reality_spx')),
                ],
              ],
              const SizedBox(height: 8),
              FeatureButton(
                label: tr(state, 'save'),
                icon: Icons.check,
                onPressed: _save,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
