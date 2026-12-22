import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/common/network_tunnel_runtime.dart';
import 'package:fl_clash/core/core.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/actions/setup_apply.dart';
import 'package:fl_clash/providers/actions/setup_profile.dart';
import 'package:fl_clash/providers/network_tunnel.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/state.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:riverpod/riverpod.dart';

import '../helpers/app_paths.dart';
import '../helpers/core_mocks.dart';
import '../helpers/preferences.dart';
import '../helpers/test_profiles.dart';

class _LocalRelay extends NetworkTunnelRuntime {
  @override
  Future<void> configure(Map<String, dynamic> config) async {}
  @override
  Future<void> stop() async {}
}

class _FailedSwitch extends SetupAction {
  @override
  Future<bool> applyProfile({bool silence = false, bool force = false}) async {
    throw const FormatException('invalid directory');
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final tunnel = NetworkTunnelSettings(
    profileId: 7,
    host: '192.0.2.3',
    pin: 'a' * 64,
    token: 't' * 48,
    privateKey: base64Encode(List.filled(32, 17)),
    publicKey: base64Encode(List.filled(32, 21)),
    ip: '10.20.1.2',
    dns: '10.20.1.1',
  );
  const state = SetupState(
    profileId: 7,
    profileLastUpdateDate: null,
    profileType: ProfileType.file,
    rules: [],
    proxyGroups: [],
    addedRules: [],
    script: null,
    overrides: ProfileOverrides(),
  );
  setUpAll(() async {
    loadAppLocalizations(const Locale('en'));
    await mockPreferences();
    globalState.packageInfo = PackageInfo(
      appName: 'FlClash',
      packageName: 'flclash',
      version: '0.9.7',
      buildNumber: '1',
    );
    final dir = await Directory.systemTemp.createTemp('wg-apply-');
    await useAppPaths(dir);
    addTearDown(() => dir.delete(recursive: true));
    registerFallbackValue(const CoreOptionsArg(testUrl: ''));
    registerFallbackValue(const ComposeProfile(Recipe(source: '/')));
    registerFallbackValue(
      const HostSettings(
        externalController: '',
        secret: '',
        externalControllerCors: ControllerCorsArg(
          allowOrigins: [],
          allowPrivateNetwork: false,
        ),
        hostCredential: '',
      ),
    );
  });

  test(
    'failed profile switch warns that the old config may still run',
    () async {
      final c = ProviderContainer(
        overrides: [
          profilesProvider.overrideWith(TestProfiles.new),
          setupActionProvider.overrideWith(_FailedSwitch.new),
          coreHandlerProvider.overrideWithValue(coreMocks().controller),
        ],
      );
      globalState.container = c;
      addTearDown(c.dispose);
      final printed = <String>[];
      final original = debugPrint;
      debugPrint = (message, {wrapWidth}) => printed.add(message ?? '');
      addTearDown(() => debugPrint = original);
      expect(await c.read(setupActionProvider.notifier).fullSetup(), isFalse);
      expect(
        printed.join(),
        contains('previous configuration may still be active'),
      );
      expect(printed.join(), contains('invalid directory'));
    },
  );

  for (final scenario in ['stop', 'resume', 'enable', 'park']) {
    test('WG $scenario during a profile apply', () async {
      final mocks = coreMocks();
      final api = mocks.api;
      var suspended = scenario == 'resume';
      var enabled = scenario != 'enable';
      final c = ProviderContainer(
        overrides: [
          profilesProvider.overrideWith(
            () => TestProfiles([
              const Profile(id: 7, autoUpdateDuration: Duration.zero),
            ]),
          ),
          currentProfileIdProvider.overrideWithBuild((_, _) => 7),
          setupStateProvider.overrideWith((_, _) => state),
          networkTunnelProvider.overrideWith(
            () => NetworkTunnelController(runtime: _LocalRelay()),
          ),
          coreHandlerProvider.overrideWithValue(mocks.controller),
          suspendProvider.overrideWith((_) => suspended),
          configInputsProvider.overrideWith(
            (_) => ConfigInputs(
              patchConfig: const PatchClashConfig(),
              appendSystemDns: false,
              bypassPrivateRoute: true,
              authentication: const AuthenticationProps(),
              tailscale: const Tailscale(),
              networkTunnel: enabled ? tunnel : null,
            ),
          ),
        ],
      );
      globalState.container = c;
      globalState.appliedConfig = const AppliedUnknown();
      addTearDown(c.dispose);
      c.read(runTimeProvider.notifier).value = 1;
      final entered = Completer<void>();
      final release = Completer<void>();
      Future<void> hold() async {
        if (entered.isCompleted) return;
        entered.complete();
        await release.future;
      }

      final sent = <Recipe>[];
      when(
        () => api.previewProfile(any(), document: any(named: 'document')),
      ).thenAnswer((call) async {
        if (!enabled) await hold();
        return const ProfilePreview(
          digest: 'd',
          report: ComposeReport(inbounds: 4),
          document:
              'proxies: [{name: A, type: http, server: 192.0.2.1, port: 8080}]',
        );
      });
      when(() => api.lastWarnings()).thenAnswer((_) async => const []);
      when(
        () => api.applyConfig(
          profile: any(named: 'profile'),
          selection: any(named: 'selection'),
          options: any(named: 'options'),
          host: any(named: 'host'),
          tailscaleInbound: any(named: 'tailscaleInbound'),
          generation: any(named: 'generation'),
        ),
      ).thenAnswer((call) async {
        sent.add((call.namedArguments[#profile] as ComposeProfile).recipe);
        return const ConfigApplyResult(digest: 'd', compose: ComposeReport());
      });
      final provider = Provider((ref) {
        final builder = SetupProfileBuilder(() => ref, () => mocks.controller);
        return SetupConfigApplier(
          ref: () => ref,
          core: () => mocks.controller,
          admit: (_) async => const Admitted(null),
          admitsTun: (_) => false,
          buildProfile: builder.build,
          recoverMissing: () => null,
          validateTunnel: (_) => hold(),
        );
      });
      final applier = c.read(provider);
      int starts = 0;
      final pending = applier.apply(
        force: true,
        silence: true,
        onUpdated: () {},
        onUnchanged: () {},
        preloadInvoke: () async {
          starts++;
        },
      );
      await Future.any([
        entered.future,
        pending.then((_) {
          if (!entered.isCompleted) fail('did not reach preflight');
        }),
      ]);
      if (scenario == 'stop') c.read(runTimeProvider.notifier).value = null;
      if (scenario == 'resume') {
        suspended = false;
        c.invalidate(suspendProvider);
      }
      if (scenario == 'enable') {
        enabled = true;
        c.invalidate(configInputsProvider);
      }
      release.complete();
      expect(await pending, isA<SetupApplied>());
      expect(starts, 1);
      expect(sent, hasLength(1));
      expect(c.read(ignoredInboundsProvider)?.count, 4);
      String kind(Recipe r) =>
          ((r.patch.single.value as Map)['proxies'] as List).last['type']
              as String;
      expect(kind(sent.single), scenario == 'stop' ? 'reject' : 'wireguard');
      if (scenario == 'park') {
        c.read(runTimeProvider.notifier).value = null;
        await applier.parkTunnel();
        await applier.parkTunnel();
        expect(sent.map(kind), ['wireguard', 'reject']);
        expect(
          jsonEncode(sent.last.toJson()),
          isNot(contains(tunnel.privateKey)),
        );
      }
    });
  }
}
