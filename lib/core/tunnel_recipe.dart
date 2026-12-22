import 'dart:convert';
import 'dart:io';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/common/network_tunnel.dart';
import 'package:fl_clash/core/core.dart';
import 'package:fl_clash/models/config.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

const tunnelAnchor = 'mode: rule\nrules:\n  - MATCH,REJECT\n';

Future<Recipe> makeTunnelRecipe(
  ProfilePreview original,
  NetworkTunnelSettings tunnel,
  String anchor,
) async {
  final document = original.document;
  if (document == null || document.isEmpty) {
    throw const FormatException('WireGuard requires a complete subscription');
  }
  final snapshot = await compute(_inject, (document, tunnel));
  return Recipe(
    source: anchor,
    inbounds: false,
    system: false,
    patch: [PatchEntry.replace(const [], snapshot)],
  );
}

Map<String, Object?> _inject((String, NetworkTunnelSettings) input) {
  final Map<String, Object?> snapshot;
  try {
    snapshot = loadPlainYaml(input.$1) as Map<String, Object?>;
  } catch (_) {
    throw const FormatException('Cannot read the WireGuard subscription');
  }
  applyNetworkTunnel(snapshot, input.$2);
  if (!input.$2.enabled) {
    // An unrelated instance can own the usual loopback port.
    (snapshot['proxies'] as List).last = _blocked;
  }
  return snapshot;
}

const _blocked = <String, dynamic>{
  'name': networkTunnelOutbound,
  'type': 'reject',
};

Recipe? blockedTunnelRecipe(Recipe active) {
  final data = active.patch.single.value as Map<String, Object?>;
  final proxies = data['proxies'] as List;
  if (proxies.last['type'] != 'wireguard') return null;
  return active.withPatch([
    PatchEntry.replace(const [], <String, Object?>{
      ...data,
      'proxies': [...proxies.take(proxies.length - 1), _blocked],
    }),
  ], hostEffects: active.hostEffects);
}

void checkTunnelResult(ConfigApplyResult result, String? expected) {
  for (final warning in result.warnings) {
    if (warning.code == 'proxy_quarantined' &&
        (warning.subject?.name == networkTunnelOutbound ||
            warning.path == 'proxies.$networkTunnelOutbound')) {
      throw const FormatException('Concord rejected the WireGuard node');
    }
  }
  if (result.digest == null || result.digest != expected) {
    throw const FormatException('WireGuard configuration changed during apply');
  }
}

// A full apply starts health checks even before engine.start. Load the
// subscription offline. Only the local WG node needs a runtime check.
String _encodeCheck(Map<String, Object?> data) => jsonEncode(data);

Future<void> _checkOffline(
  Map<String, Object?> config,
  Directory home,
  String executable,
) async {
  final file = File(p.join(home.path, 'check.json'));
  try {
    await file.writeAsString(await compute(_encodeCheck, config));
    final check = await Process.run(
      executable,
      ['-t', '-c', file.path],
      workingDirectory: home.path,
      stdoutEncoding: utf8,
      stderrEncoding: utf8,
    );
    if (check.exitCode != 0) {
      throw const FormatException('Concord rejected the WireGuard profile');
    }
  } finally {
    if (await file.exists()) await file.delete();
  }
}

Future<void> validateTunnelRecipe(Recipe recipe, {String? corePath}) async {
  final home = await Directory.systemTemp.createTemp('flclash-wg-');
  try {
    final data = recipe.patch.single.value as Map<String, Object?>;
    final proxies = data['proxies'] as List;
    final wg = Map<String, dynamic>.from(proxies.last as Map);
    final active = wg['type'] == 'wireguard';
    await _checkOffline(
      {
        ...data,
        'proxies': [
          ...proxies.take(proxies.length - 1),
          if (active)
            {...wg, 'private-key': base64Encode(List.filled(32, 17))}
          else
            wg,
        ],
      },
      home,
      corePath ?? appPath.corePath,
    );
    if (!active) return;
    final sink = await RawDatagramSocket.bind(InternetAddress.loopbackIPv4, 0);
    try {
      wg['peers'] = [
        {...(wg['peers'] as List).single as Map, 'port': sink.port},
      ];
      await _checkPeer(wg, home, corePath);
    } finally {
      sink.close();
    }
  } finally {
    await home.delete(recursive: true);
  }
}

Future<void> _checkPeer(
  Map<String, dynamic> wg,
  Directory home,
  String? corePath,
) async {
  final service = CoreService.validation(corePath: corePath);
  try {
    final source = File(p.join(home.path, 'base.yaml'));
    await source.writeAsString(tunnelAnchor);
    final probe = Recipe(
      source: source.path,
      system: false,
      inbounds: false,
      hostEffects: false,
      patch: [
        const PatchEntry.replace(['geo-auto-update'], false),
        PatchEntry.replace(const ['proxies'], [wg]),
      ],
    );
    await service.start();
    final api = service.api;
    await api.init(home: home.path);
    final preview = await api.previewProfile(probe);
    final result = await api.applyConfig(
      profile: ComposeProfile(probe),
      selection: const {},
      options: const CoreOptionsArg(testUrl: ''),
      host: const HostSettings(
        externalController: '',
        secret: '',
        externalControllerCors: ControllerCorsArg(
          allowOrigins: [],
          allowPrivateNetwork: false,
        ),
        hostCredential: '',
      ),
      tailscaleInbound: const TailscaleInbound().toJson(),
    );
    checkTunnelResult(result, preview.digest);
  } on CoreMethodException catch (error) {
    if (error.kind != 'rejected') rethrow;
    throw const FormatException('Concord rejected the WireGuard profile');
  } finally {
    await service.close();
  }
}
