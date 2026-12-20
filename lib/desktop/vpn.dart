// Linux V2Ray client: runs the bundled official Xray-core binary as a
// subprocess with a loopback SOCKS5 inbound; WebKit's proxy settings are
// pointed at it (browser-only, not device-wide). Reuses the Android
// model/parser/config builder (lib/features/vpn_model.dart) verbatim.
//
// Rules (same as Android): no bundled servers/configs/free lists — only
// links the user pastes; credentials never logged (scrubSecrets on every
// core log line); server list stored in a 0600 file; Xray config written
// to a 0600 temp file and deleted on stop.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../features/vpn_model.dart';
import 'store.dart';

enum VpnState { off, starting, on, failed }

class XrayManager {
  XrayManager({required this.onChanged});
  final void Function() onChanged;

  VpnState state = VpnState.off;
  VpnServer? activeServer;
  String? lastError;
  final List<String> logs = [];
  Process? _process;
  File? _configFile;
  StreamSubscription<String>? _outSub;
  StreamSubscription<String>? _errSub;

  bool get isRunning => state == VpnState.on;
  String get socksUri => 'socks5://$kSocksHost:$kSocksPort';
  String get killSwitchUri => 'socks5://$kSocksHost:$kKillSwitchPort';

  /// Locates the Xray binary: $NETLINE_XRAY, then next to the executable
  /// (AppImage layout: usr/bin/xray beside usr/bin/netline, or ../xray/),
  /// then PATH. Null when absent (UI says so; no fake connect).
  static String? findBinary() {
    final env = Platform.environment['NETLINE_XRAY'];
    if (env != null && env.isNotEmpty && File(env).existsSync()) return env;
    final exeDir = File(Platform.resolvedExecutable).parent.path;
    for (final candidate in [
      '$exeDir/xray',
      '$exeDir/../xray/xray',
      '$exeDir/xray/xray',
    ]) {
      if (File(candidate).existsSync()) return candidate;
    }
    for (final dir in (Platform.environment['PATH'] ?? '').split(':')) {
      if (dir.isNotEmpty && File('$dir/xray').existsSync()) {
        return '$dir/xray';
      }
    }
    return null;
  }

  void _log(String line, VpnServer? server) {
    final scrubbed = scrubSecrets(line,
        knownSecrets: [if (server != null) server.credential]);
    logs.add(scrubbed);
    if (logs.length > 200) logs.removeRange(0, logs.length - 200);
    onChanged();
  }

  Future<bool> start(VpnServer server, List<String> dnsServers) async {
    await stop();
    final binary = findBinary();
    if (binary == null) {
      state = VpnState.failed;
      lastError = 'xray-missing';
      onChanged();
      return false;
    }
    final errors = server.validate();
    if (errors.isNotEmpty) {
      state = VpnState.failed;
      lastError = errors.join(', ');
      onChanged();
      return false;
    }
    state = VpnState.starting;
    activeServer = server;
    lastError = null;
    onChanged();
    try {
      final config = buildXrayConfig(server,
          mode: VpnMode.browser, dnsServers: dnsServers);
      _configFile = File(
          '${Directory.systemTemp.path}/netline-xray-${DateTime.now().microsecondsSinceEpoch}.json');
      await _configFile!.writeAsString(jsonEncode(config), flush: true);
      await Process.run('chmod', ['600', _configFile!.path]);
      _process = await Process.start(binary, ['run', '-c', _configFile!.path]);
      _outSub = _process!.stdout
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .listen((l) => _log(l, server));
      _errSub = _process!.stderr
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .listen((l) => _log(l, server));
      var exited = false;
      _process!.exitCode.then((code) {
        exited = true;
        if (state == VpnState.on || state == VpnState.starting) {
          state = VpnState.failed;
          lastError = 'xray exited ($code)';
          onChanged();
        }
      });
      // Wait until the SOCKS port accepts (or the core dies).
      for (var i = 0; i < 50 && !exited; i++) {
        try {
          final socket = await Socket.connect(kSocksHost, kSocksPort,
              timeout: const Duration(milliseconds: 300));
          await socket.close();
          state = VpnState.on;
          _log('Xray SOCKS listening on $kSocksHost:$kSocksPort', server);
          onChanged();
          return true;
        } catch (_) {
          await Future.delayed(const Duration(milliseconds: 200));
        }
      }
      state = VpnState.failed;
      lastError ??= 'xray did not open SOCKS port';
      await stop(keepState: true);
      onChanged();
      return false;
    } catch (e) {
      state = VpnState.failed;
      lastError = scrubSecrets(e.toString(),
          knownSecrets: [server.credential]);
      onChanged();
      return false;
    }
  }

  Future<void> stop({bool keepState = false}) async {
    await _outSub?.cancel();
    await _errSub?.cancel();
    _outSub = null;
    _errSub = null;
    _process?.kill();
    _process = null;
    if (_configFile != null && await _configFile!.exists()) {
      await _configFile!.delete();
    }
    _configFile = null;
    if (!keepState) {
      state = VpnState.off;
      activeServer = null;
    }
    onChanged();
  }

  /// TCP connect latency to the server (ms), null when unreachable.
  /// This is a plain reachability ping, labelled as such in the UI.
  static Future<int?> pingMs(VpnServer server) async {
    final sw = Stopwatch()..start();
    try {
      final socket = await Socket.connect(server.address, server.port,
          timeout: const Duration(seconds: 5));
      sw.stop();
      await socket.close();
      return sw.elapsedMilliseconds;
    } catch (_) {
      return null;
    }
  }
}

/// Server list persistence (0600 — contains user credentials).
class VpnStore {
  static const _file = 'vpn_servers.json';
  List<VpnServer> servers = [];
  String? selectedId;

  Future<void> load() async {
    final raw = await readJsonFile(_file);
    if (raw is Map) {
      servers = [
        for (final s in (raw['servers'] as List? ?? []))
          VpnServer.fromJson(Map<String, dynamic>.from(s as Map)),
      ];
      selectedId = raw['selectedId']?.toString();
    }
  }

  Future<void> save() => writeJsonFile(
        _file,
        {
          'servers': [for (final s in servers) s.toJson()],
          'selectedId': selectedId,
        },
        private: true,
      );
}
