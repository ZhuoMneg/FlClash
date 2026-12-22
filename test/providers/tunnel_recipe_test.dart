import 'dart:convert';
import 'dart:io';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/common/network_tunnel.dart';
import 'package:fl_clash/common/network_tunnel_runtime.dart';
import 'package:fl_clash/core/core.dart';
import 'package:fl_clash/core/tunnel_recipe.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/network_tunnel.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:riverpod/riverpod.dart';

import '../helpers/app_paths.dart';

class _DirectoryRuntime extends NetworkTunnelRuntime {
  final configs = <Map<String, dynamic>>[];
  int stops = 0;

  @override
  Future<void> configure(Map<String, dynamic> config) async {
    configs.add(config);
  }

  @override
  Future<void> stop() async {
    stops++;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final key = base64Encode(List.filled(32, 17));
  final tunnel = NetworkTunnelSettings(
    profileId: 1,
    host: '192.0.2.3',
    pin: 'a' * 64,
    privateKey: key,
    publicKey: base64Encode(List.filled(32, 21)),
    token: 't' * 48,
    ip: '10.20.1.2',
    dns: '10.20.1.1',
  );
  const preview = ProfilePreview(
    document: '''
proxies:
  - {name: A, type: socks5, server: 192.0.2.1, port: 1080}
  - {name: B, type: http, server: 192.0.2.2, port: 8080, dialer-proxy: A}
rules:
  - MATCH,A
''',
  );
  test(
    'runtime patch is frozen after script processing with relay on or off',
    () async {
      for (final enabled in [true, false]) {
        final recipe = await makeTunnelRecipe(
          preview,
          tunnel.copyWith(enabled: enabled),
          'base.yaml',
        );
        expect(recipe.script, isNull);
        expect(recipe.patch.single.path, isEmpty);
        expect(recipe.patch.single.op, PatchOp.replace);
        final doc = recipe.patch.single.value as Map;
        final nodes = doc['proxies'] as List;
        expect(nodes.first['dialer-proxy'], networkTunnelOutbound);
        expect(nodes[1]['dialer-proxy'], 'A');
        if (enabled) {
          expect(nodes.last['private-key'], key);
          expect(nodes.last['peers'].single['port'], networkTunnelPort);
        } else {
          expect(nodes.last['type'], 'reject');
          expect(nodes.last['name'], networkTunnelOutbound);
          expect(jsonEncode(recipe.toJson()), isNot(contains(key)));
        }
        expect(jsonEncode(recipe.toJson()), isNot(contains(tunnel.token)));
        expect(preview.document, isNot(contains(key)));
        expect(tunnelAnchor, isNot(contains(key)));
      }
    },
  );
  test('missing previews and invalid keys fail before pushing', () async {
    await expectLater(
      makeTunnelRecipe(const ProfilePreview(), tunnel, 'base'),
      throwsFormatException,
    );
    await expectLater(
      makeTunnelRecipe(preview, tunnel.copyWith(privateKey: 'corrupt'), 'base'),
      throwsFormatException,
    );
  });
  test('only WG quarantine and invalid digests block the tunnel', () {
    const problem = WarningInfo(
      level: 'warning',
      message: 'bad node',
      code: 'proxy_quarantined',
      path: 'proxies.$networkTunnelOutbound',
    );
    const unrelated = WarningInfo(
      level: 'warning',
      message: 'bad node',
      code: 'proxy_quarantined',
      path: 'proxies.other',
    );
    for (final result in const [
      ConfigApplyResult(),
      ConfigApplyResult(digest: 'old'),
      ConfigApplyResult(digest: 'ok', warnings: [problem]),
    ]) {
      expect(() => checkTunnelResult(result, 'ok'), throwsFormatException);
    }
    checkTunnelResult(
      const ConfigApplyResult(digest: 'ok', warnings: [unrelated]),
      'ok',
    );
  });
  setUpAll(() async {
    final temp = await Directory.systemTemp.createTemp('relay-fixture');
    await useAppPaths(temp);
    addTearDown(() => temp.delete(recursive: true));
  });
  test('stopping supersedes a delayed directory rollback', () async {
    final runtime = _DirectoryRuntime();
    final scoped = ProviderContainer(
      overrides: [
        networkTunnelProvider.overrideWith(
          () => NetworkTunnelController(runtime: runtime),
        ),
      ],
    );
    addTearDown(scoped.dispose);
    final relay = scoped.read(networkTunnelProvider.notifier);
    if (!relay.available) return;
    const first = NetworkTunnelSettings(
      host: '192.0.2.1',
      privateKey: 'local-secret',
      token: 'fixture',
    );
    final second = first.copyWith(host: '192.0.2.2');
    await relay.use(first);
    await relay.use(second);
    await relay.restore(second, first);
    expect(relay.running, first);
    expect(
      runtime.configs.singleWhere((c) => c['host'] == second.host),
      isNot(contains('privateKey')),
    );
    await relay.use(second);
    await Future.wait([relay.use(null), relay.restore(second, first)]);
    expect(relay.running, isNull);
    expect(runtime.stops, 1);
    expect(runtime.configs, hasLength(4));
  });
}
