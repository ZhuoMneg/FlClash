import 'dart:async';

import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/network_tunnel.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/state.dart';
import 'package:fl_clash/views/network_tunnel.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/widgets.dart';

import '../helpers/test_app.dart';

class _Tunnel extends NetworkTunnelController {
  _Tunnel(this.poll, this.onRefresh);

  final Future<Map<String, dynamic>> Function()? poll;
  final Future<bool> Function()? onRefresh;

  @override
  Future<Map<String, dynamic>> status() async =>
      poll == null ? {'running': true, 'received': 0} : await poll!();

  @override
  Future<bool> refresh() =>
      onRefresh == null ? throw StateError('offline') : onRefresh!();
}

void main() {
  Future<ProviderContainer> pumpPage(
    WidgetTester tester,
    NetworkTunnelSettings settings, {
    Future<Map<String, dynamic>> Function()? poll,
    Future<bool> Function()? onRefresh,
    int? profileId = 1,
  }) async {
    final tunnel = _Tunnel(poll, onRefresh);
    final container = ProviderContainer(
      overrides: [
        currentProfileIdProvider.overrideWithBuild((_, _) => profileId),
        networkSettingProvider.overrideWithBuild(
          (_, _) => NetworkProps(networkTunnel: settings),
        ),
        coreStatusProvider.overrideWithBuild((_, _) => CoreStatus.connected),
        networkTunnelProvider.overrideWith(() => tunnel),
      ],
    );
    globalState.container = container;
    container.read(viewSizeProvider.notifier).value = const Size(1200, 1000);
    await tester.binding.setSurfaceSize(const Size(1200, 1000));
    addTearDown(() async {
      await tester.binding.setSurfaceSize(null);
      container.dispose();
    });
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const TestApp(locale: Locale('en'), child: NetworkTunnelView()),
      ),
    );
    await tester.pumpAndSettle();
    return container;
  }

  testWidgets('unconfigured page offers import without enabling a tunnel', (
    tester,
  ) async {
    await pumpPage(tester, const NetworkTunnelSettings());
    expect(find.text('Configuration required'), findsOneWidget);
    expect(find.text('Import tunnel configuration'), findsOneWidget);
    expect(find.text('Disable both'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'independent switches, one-click disable and refresh failure are safe',
    (tester) async {
      const fallbacks = [
        NetworkTunnelDirectory(host: '198.51.100.20', pin: 'test-pin'),
      ];
      final container = await pumpPage(
        tester,
        const NetworkTunnelSettings(
          host: '192.0.2.10',
          token: 'test-token',
          privateKey: 'test-key',
          profileId: 1,
          fallbacks: fallbacks,
        ),
      );
      await tester.tap(find.text('Refresh endpoint'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('Could not refresh the endpoint'), findsOneWidget);
      await tester.tap(find.text('WireGuard'));
      await tester.pumpAndSettle();
      var settings = container.read(networkSettingProvider).networkTunnel;
      expect(settings.enabled, isFalse);
      expect(settings.extension, isTrue);
      expect(
        find.text('WireGuard is off; the extension cannot connect'),
        findsOneWidget,
      );
      await tester.tap(find.text('WireGuard'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Disable both'));
      await tester.pumpAndSettle();
      settings = container.read(networkSettingProvider).networkTunnel;
      expect(settings.enabled || settings.extension, isFalse);
      expect(settings.fallbacks, fallbacks);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('an import needs a selected subscription', (tester) async {
    await pumpPage(tester, const NetworkTunnelSettings(), profileId: null);
    await tester.tap(find.text('Import tunnel configuration'));
    await tester.pump();
    expect(find.text('Select the office subscription first.'), findsOneWidget);
  });

  testWidgets('a failed refresh keeps the known endpoint', (tester) async {
    const settings = NetworkTunnelSettings(
      host: '192.0.2.10',
      token: 'test-token',
      privateKey: 'test-key',
      profileId: 1,
    );
    final result = Completer<bool>();
    final container = await pumpPage(
      tester,
      settings,
      poll: () async => {'running': true, 'home': '192.0.2.123:4567'},
      onRefresh: () => result.future,
    );
    await tester.tap(find.text('Refresh endpoint'));
    await tester.pump();
    result.complete(false);
    await tester.pumpAndSettle();
    expect(find.text('Could not refresh the endpoint'), findsOneWidget);
    expect(find.text('192.0.2.123:4567'), findsOneWidget);
    container.read(currentProfileIdProvider.notifier).value = 2;
    await tester.pump();
    expect(find.text('Could not refresh the endpoint'), findsNothing);
    expect(find.text('192.0.2.123:4567'), findsNothing);
    expect(
      find.text('Configuration belongs to another subscription'),
      findsOneWidget,
    );
  });

  for (final change in ['core', 'settings', 'profile']) {
    testWidgets('$change changes discard cached and in-flight tunnel status', (
      tester,
    ) async {
      const oldEndpoint = '192.0.2.123:15140';
      const newEndpoint = '192.0.2.124:15141';
      const settings = NetworkTunnelSettings(
        host: '198.51.100.97',
        token: 'test-token',
        privateKey: 'test-key',
        profileId: 1,
      );
      final pending = <Completer<Map<String, dynamic>>>[];
      var first = true;
      final container = await pumpPage(
        tester,
        settings,
        poll: () {
          if (first) {
            first = false;
            return Future.value({'running': true, 'home': oldEndpoint});
          }
          final reply = Completer<Map<String, dynamic>>();
          pending.add(reply);
          return reply.future;
        },
      );
      expect(find.text(oldEndpoint), findsOneWidget);
      await tester.pump(const Duration(seconds: 3));
      expect(pending, hasLength(1));
      switch (change) {
        case 'core':
          container.read(coreStatusProvider.notifier).value =
              CoreStatus.disconnected;
          container.read(coreStatusProvider.notifier).value =
              CoreStatus.connected;
        case 'settings':
          container.read(networkSettingProvider.notifier).value = NetworkProps(
            networkTunnel: settings.copyWith(port: 27035),
          );
        case 'profile':
          container.read(currentProfileIdProvider.notifier).value = 2;
          container.read(currentProfileIdProvider.notifier).value = 1;
      }
      await tester.pump();
      expect(find.text(oldEndpoint), findsNothing);
      expect(pending.length, greaterThan(1));
      pending.last.complete({'running': true, 'home': newEndpoint});
      await tester.pumpAndSettle();
      expect(find.text(newEndpoint), findsOneWidget);
      for (final reply in pending.take(pending.length - 1)) {
        if (change == 'core') {
          reply.completeError(StateError('old core reply'));
        } else {
          reply.complete({'running': true, 'home': oldEndpoint});
        }
      }
      await tester.pump();
      expect(find.text(oldEndpoint), findsNothing);
      expect(find.text(newEndpoint), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });
  }
}
