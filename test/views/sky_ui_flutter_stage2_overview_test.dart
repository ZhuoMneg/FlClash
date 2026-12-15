import 'dart:async';
import 'dart:io';

import 'package:fl_clash/core/controller.dart';
import 'package:fl_clash/core/interface.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/providers/outbound_ip.dart';
import 'package:fl_clash/providers/routed_probe.dart';
import 'package:fl_clash/state.dart';
import 'package:mocktail/mocktail.dart';
import 'package:package_info_plus/package_info_plus.dart';

import 'package:fl_clash/common/preferences.dart';
import 'package:fl_clash/views/sky_ui/bridge.dart';
import 'package:fl_clash/views/sky_ui/flutter/models/sky_snapshot.dart';
import 'package:fl_clash/views/sky_ui/flutter/pages/sky_overview_page.dart';
import 'package:fl_clash/views/sky_ui/flutter/sky_native_view.dart';
import 'package:fl_clash/views/sky_ui/flutter/widgets/sky_switch.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart' show StateProvider;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/app_paths.dart';

class _MockCore extends Mock implements CoreHandlerInterface {}

PackageInfo _emptyPackageInfo() =>
    PackageInfo(appName: '', packageName: '', version: '', buildNumber: '');

void _restorePackageInfo() {
  PackageInfo previous;
  try {
    previous = globalState.packageInfo;
  } catch (_) {
    previous = _emptyPackageInfo();
  }
  addTearDown(() => globalState.packageInfo = previous);
}

class _RecordingProbe extends OutboundIpProbe {
  int watches = 0;
  int unwatches = 0;

  @override
  void watch(String target) {
    watches++;
    super.watch(target);
  }

  @override
  void unwatch(String target) {
    unwatches++;
    super.unwatch(target);
  }
}

Map<String, Object?> _snapshot({bool running = true, bool ready = true}) => {
  'coreStatus': running ? 'connected' : 'disconnected',
  'running': running,
  'startedAt': 1000,
  'mode': 'rule',
  'sysProxy': false,
  'tun': true,
  'mixedPort': 7890,
  'up': 1024,
  'down': 1048576,
  'totalUp': 2048,
  'totalDown': 1073741824,
  'exitIp': '203.0.113.8',
  'exitNode': 'Node B',
  'exitPhase': 'fresh',
  'groupName': 'PROXY',
  'activeProfileId': '1',
  'groups': [
    {
      'name': 'PROXY',
      'type': 'Selector',
      'now': 'AUTO',
      'all': [
        {'name': 'AUTO', 'proto': 'URLTest', 'isGroup': true},
        {'name': 'Node A', 'proto': 'VLESS', 'delay': 42},
      ],
    },
    {
      'name': 'AUTO',
      'type': 'URLTest',
      'now': 'Node A',
      'all': [
        {'name': 'Node A', 'proto': 'VLESS', 'delay': 42},
      ],
    },
  ],
  'tunnel': {
    'config': ready
        ? {
            'primaryDirectory': {'address': 'directory.example:51820'},
            'fallbackDirectories': <Object>[],
          }
        : null,
    'profileId': ready ? '1' : null,
    'enabled': false,
    'routes': false,
    'status': <String, Object?>{},
  },
};

Finder _key(String name) => find.byKey(ValueKey(name));

Finder _switch(String label) => find.byWidgetPredicate(
  (widget) => widget is SkySwitch && widget.label == label,
);

Future<void> _prepare(
  WidgetTester tester, [
  Size size = const Size(1280, 960),
]) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  await tester.runAsync(() async {
    SharedPreferences.setMockInitialValues({});
    await preferences.rebind();
  });
}

Widget _host(Widget child) => WidgetsApp(
  color: const Color(0xffffffff),
  builder: (_, _) => ProviderScope(child: child),
);

void main() {
  test('snapshot parses bridge fields and nested proxy groups', () {
    final data = SkySnapshotData.fromMap(_snapshot());
    expect(data.running, isTrue);
    expect(data.coreStatus, 'connected');
    expect(data.mixedPort, 7890);
    expect(data.sysProxy, isFalse);
    expect(data.tun, isTrue);
    expect(data.groups.first.name, 'PROXY');
    expect(data.groups.first.all.last.name, 'Node A');
    expect(data.groups.first.all.last.delay, 42);
    expect(data.exitIp, '203.0.113.8');
    expect(() => data.groups.clear(), throwsUnsupportedError);
    expect(() => data.groups.first.all.clear(), throwsUnsupportedError);
    expect(SkySnapshotData.empty.running, isFalse);
    expect(SkySnapshotData.fromMap(const {}).groups, isEmpty);
  });

  test('speed, totals and uptime use prototype units and precision', () {
    expect(fmtSpeed(0), (value: '0', unit: 'KB/s'));
    expect(fmtSpeed(512), (value: '512', unit: 'B/s'));
    expect(fmtSpeed(1536), (value: '1.5', unit: 'KB/s'));
    expect(fmtSpeed(1048576), (value: '1.00', unit: 'MB/s'));
    expect(fmtBytes(0), '0 B');
    expect(fmtBytes(1536), '1.5 KB');
    expect(fmtBytes(1073741824), '1.0 GB');
    expect(fmtUptime(1000, true, nowMs: 3724000), '01:02:03');
    expect(fmtUptime(1000, false, nowMs: 3724000), '00:00:00');
    expect(fmtUptime(5000, true, nowMs: 1000), '00:00:00');
  });

  test('current exit resolves nested groups and stopped or direct modes', () {
    final raw = _snapshot();
    final exit = currentExit(SkySnapshotData.fromMap(raw));
    expect(exit.name, 'Node B');
    expect(exit.detail, '出口 IP 探测所用线路');
    raw.remove('exitNode');
    expect(currentExit(SkySnapshotData.fromMap(raw)).name, '待探测');
    expect(exit.mode, '规则');
    raw['mode'] = 'direct';
    expect(currentExit(SkySnapshotData.fromMap(raw)).name, '直连');
    raw['running'] = false;
    expect(currentExit(SkySnapshotData.fromMap(raw)).name, '核心已停止');
  });

  test('tunnel status reflects binding, route blocking and disabled core', () {
    final raw = _snapshot();
    expect(tunnelStatus(SkySnapshotData.fromMap(raw)).ready, isTrue);
    expect(tunnelStatus(SkySnapshotData.fromMap(raw)).label, '已停用');
    final tunnel = raw['tunnel']! as Map<String, Object?>;
    tunnel['routes'] = true;
    expect(
      tunnelStatus(SkySnapshotData.fromMap(raw)).state,
      SkyTunnelState.blocked,
    );
    raw['running'] = false;
    expect(tunnelStatus(SkySnapshotData.fromMap(raw)).label, '核心已停止');
    expect(
      tunnelStatus(SkySnapshotData.fromMap(_snapshot(ready: false))).label,
      '未配置隧道',
    );
  });

  test('tunnel status uses current bridge peer and recent receive time', () {
    final raw = _snapshot();
    final tunnel = raw['tunnel']! as Map<String, Object?>;
    tunnel['enabled'] = true;
    tunnel['status'] = {
      'running': true,
      'home': '198.51.100.1:51820',
      'physical': '192.0.2.1:50000',
      'received': 1024,
      'directoryIndex': 0,
      'lastReply': 90000,
      'errorCode': 'directoryLookupFailed',
    };
    final status = tunnelStatus(SkySnapshotData.fromMap(raw), nowMs: 100000);
    expect(status.state, SkyTunnelState.ok);
    expect(status.label, '已连通');
    expect(status.peer, '198.51.100.1:51820');
    expect(status.current, isNull);
    expect(status.directoryWarning, '目录查询失败');
    expect(status.traffic, contains('1.0\u00a0KB'));
    expect(tunnelDisplay(status), contains('已发现对端 198.51.100.1:51820'));
    expect(
      tunnelStatus(SkySnapshotData.fromMap(raw), nowMs: 150001).state,
      SkyTunnelState.waiting,
    );
  });

  testWidgets('Routing drops imported rules from older versions of one profile', (
    tester,
  ) async {
    await _prepare(tester);
    final home = Directory.systemTemp.createTempSync('sky-rules-');
    addTearDown(() => home.deleteSync(recursive: true));
    await tester.runAsync(() => useAppPaths(home));
    _restorePackageInfo();
    globalState.packageInfo = PackageInfo(
      appName: 'test',
      packageName: 'test',
      version: '1',
      buildNumber: '1',
    );
    final profile = Profile(
      id: 1,
      type: ProfileType.url,
      url: 'https://example.com/profile',
      autoUpdateDuration: Duration.zero,
      lastUpdateDate: DateTime.utc(2026, 1, 1),
    );
    final current = StateProvider((_) => profile);
    final core = _MockCore();
    final older = Completer<Map<String, dynamic>>();
    final newer = Completer<Map<String, dynamic>>();
    var reads = 0;
    when(() => core.readConfig(any())).thenAnswer((_) => switch (reads++) {
      0 => Future.value({'rule': ['DOMAIN,initial.example,DIRECT']}),
      1 => older.future,
      2 => newer.future,
      _ => throw StateError('Unexpected config read'),
    });
    final container = ProviderContainer(
      overrides: [
        coreHandlerProvider.overrideWithValue(CoreController.scoped(core)),
        coreStatusProvider.overrideWithBuild((_, _) => CoreStatus.connected),
        currentProfileProvider.overrideWith((ref) => ref.watch(current)),
        profilesProvider.overrideWithValue([profile]),
        globalRulesProvider.overrideWithBuild((_, _) => Stream.value([])),
        profileRulesProvider(1).overrideWithBuild((_, _) => Stream.value([])),
        profileDisabledRuleIdsProvider(1).overrideWithBuild(
          (_, _) => Stream.value([]),
        ),
      ],
    );
    addTearDown(container.dispose);
    container.read(currentProfileIdProvider.notifier).value = 1;
    container.listen(currentProfileIdProvider, (_, _) {});
    late SkyUiBridge bridge;
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: Consumer(
          builder: (context, ref, _) {
            bridge = SkyUiBridge(ref, context);
            return const SizedBox.shrink();
          },
        ),
      ),
    );

    Future<Object?> refresh() => bridge.dispatch('refresh', {'page': 'routing'});
    Iterable<String> imported() =>
        SkySnapshotData.fromMap(bridge.snapshot(page: 'profiles')).rules
            .where((rule) => rule.imported)
            .map((rule) => rule.payload);
    await refresh();
    expect(imported(), ['initial.example']);

    container.read(current.notifier).state = profile.copyWith(
      lastUpdateDate: DateTime.utc(2026, 1, 2),
    );
    expect(imported(), isEmpty);
    final oldRequest = refresh();
    container.read(current.notifier).state = profile.copyWith(
      lastUpdateDate: DateTime.utc(2026, 1, 3),
    );
    expect(imported(), isEmpty);
    final newRequest = refresh();
    newer.complete({'rule': ['DOMAIN,new.example,DIRECT']});
    await newRequest;
    expect(imported(), ['new.example']);
    older.complete({'rule': ['DOMAIN,old.example,DIRECT']});
    await oldRequest;
    expect(imported(), ['new.example']);
    await refresh();
    expect(reads, 3);
  });

  testWidgets('overview opens without workbench and shows running data', (
    tester,
  ) async {
    await _prepare(tester);
    await tester.pumpWidget(
      _host(SkyNativeView(snapshotOverride: () => _snapshot())),
    );
    await tester.pump();
    expect(find.byType(SkyOverviewPage), findsOneWidget);
    expect(_key('sky-current-destination'), findsNothing);
    expect(find.text('对比 WebView2 原版'), findsNothing);
    expect(find.text('运行中'), findsOneWidget);
    expect(find.text('Node B'), findsOneWidget);
    expect(find.text('出口 IP 探测所用线路'), findsOneWidget);
    expect(find.text('203.0.113.8'), findsOneWidget);
    expect(_key('sky-overview-power'), findsOneWidget);
    expect(_key('sky-overview-fibers'), findsOneWidget);
    expect(
      find.descendant(
        of: _key('sky-overview-fibers'),
        matching: find.byType(CustomPaint),
        matchRoot: true,
      ),
      findsWidgets,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('minimal provider scope falls back safely', (tester) async {
    await _prepare(tester);
    _restorePackageInfo();
    globalState.packageInfo = _emptyPackageInfo();
    await tester.pumpWidget(_host(const SkyNativeView()));
    await tester.pump();
    expect(find.byType(SkyOverviewPage), findsOneWidget);
    expect(find.text('已停止'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('stopped state and IP visibility follow the snapshot', (
    tester,
  ) async {
    await _prepare(tester);
    final raw = _snapshot(running: false);
    await tester.pumpWidget(_host(SkyNativeView(snapshotOverride: () => raw)));
    await tester.pump();
    expect(find.text('已停止'), findsOneWidget);
    expect(find.text('核心已停止'), findsWidgets);
    expect(find.text('00:00:00'), findsOneWidget);
    expect(find.text('203.0.113.8'), findsNothing);
    expect(_key('sky-overview-fibers'), findsNothing);
    raw['running'] = true;
    raw['hideIp'] = true;
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('•••••'), findsOneWidget);
    expect(find.text('203.0.113.8'), findsNothing);
    raw['exitIp'] = null;
    raw['exitPhase'] = 'failed';
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('查询失败'), findsOneWidget);
    raw['exitPhase'] = 'probing';
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('查询中…'), findsOneWidget);
    expect(_key('sky-overview-fibers'), findsOneWidget);
    raw['running'] = false;
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 551));
    expect(_key('sky-overview-fibers'), findsNothing);
    expect(tester.binding.hasScheduledFrame, isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('dispatch refreshes immediately and displays returned feedback', (
    tester,
  ) async {
    await _prepare(tester);
    final raw = _snapshot();
    await tester.pumpWidget(
      _host(
        SkyNativeView(
          snapshotOverride: () => raw,
          onDispatchOverride: (action, args) {
            raw['mode'] = args['mode'];
            return {'message': '已切换出站模式'};
          },
        ),
      ),
    );
    await tester.tap(find.text('全局'));
    await tester.pump();
    expect(find.text('所有请求使用 GLOBAL 策略组当前选择的节点。'), findsOneWidget);
    expect(find.text('已切换出站模式'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(find.text('所有请求直接连接目的地址。'), findsOneWidget);
  });

  testWidgets('overview dispatches bridge actions with precise payloads', (
    tester,
  ) async {
    await _prepare(tester);
    final calls = <(String, Map<String, Object?>)>[];
    await tester.pumpWidget(
      _host(
        SkyNativeView(
          snapshotOverride: () => _snapshot(),
          onDispatchOverride: (action, args) {
            calls.add((action, args));
            return null;
          },
        ),
      ),
    );
    await tester.pump();
    await tester.tap(_key('sky-overview-power'));
    await tester.tap(_key('sky-overview-refresh-exit'));
    await tester.tap(_switch('系统代理'));
    await tester.tap(_switch('虚拟网卡'));
    for (final label in ['规则', '全局', '直连']) {
      await tester.tap(find.text(label));
    }
    await tester.ensureVisible(_switch('WireGuard 隧道'));
    await tester.tap(_switch('WireGuard 隧道'));
    await tester.pump();
    expect(calls.map((call) => call.$1), [
      'power',
      'refreshExit',
      'takeover',
      'takeover',
      'mode',
      'mode',
      'mode',
      'tunnelToggle',
    ]);
    expect(calls.map((call) => call.$2), [
      {'enabled': false},
      <String, Object?>{},
      {'key': 'sysProxy', 'enabled': true},
      {'key': 'tun', 'enabled': false},
      {'mode': 'rule'},
      {'mode': 'global'},
      {'mode': 'direct'},
      {'enabled': true},
    ]);
    expect(tester.takeException(), isNull);
  });

  testWidgets('tunnel link and unready switch navigate to tunnel tab', (
    tester,
  ) async {
    await _prepare(tester);
    final calls = <String>[];
    Widget view() => _host(
      SkyNativeView(
        snapshotOverride: () => _snapshot(ready: false),
        onDispatchOverride: (action, args) {
          calls.add(action);
          return null;
        },
      ),
    );
    await tester.pumpWidget(view());
    await tester.pump();
    await tester.ensureVisible(_key('sky-overview-tunnel-link'));
    await tester.tap(_key('sky-overview-tunnel-link'));
    await tester.pump();
    expect(tester.widget<Text>(_key('sky-current-destination')).data, '隧道');
    await tester.tap(_key('sky-nav-overview'));
    await tester.pump();
    await tester.ensureVisible(_switch('WireGuard 隧道'));
    await tester.tap(_switch('WireGuard 隧道'));
    await tester.pump();
    expect(tester.widget<Text>(_key('sky-current-destination')).data, '隧道');
    expect(calls, isNot(contains('tunnelToggle')));
  });

  testWidgets('narrow controls stack without overflow', (tester) async {
    await _prepare(tester, const Size(520, 900));
    await tester.pumpWidget(
      _host(SkyNativeView(snapshotOverride: () => _snapshot())),
    );
    await tester.pump();
    final traffic = tester.getRect(_key('sky-overview-traffic'));
    final takeover = tester.getRect(_key('sky-overview-takeover'));
    expect(takeover.top, greaterThanOrEqualTo(traffic.bottom));
    expect(tester.takeException(), isNull);
  });
  testWidgets('bridge-backed native view starts the real routed IP probe', (
    tester,
  ) async {
    await _prepare(tester);
    _restorePackageInfo();
    registerFallbackValue(const OutboundIpParams(timeout: 0));
    globalState.packageInfo = PackageInfo(
      appName: 'test',
      packageName: 'test',
      version: '1',
      buildNumber: '1',
    );
    final core = _MockCore();
    final probe = _RecordingProbe();
    when(() => core.outboundIp(any())).thenAnswer(
      (_) async => const OutboundIpResult(
        url: 'https://www.cloudflare.com/cdn-cgi/trace',
        body: 'ip=203.0.113.77\nloc=US\n',
        coreEpoch: 1,
        routeVersion: 1,
      ),
    );
    final container = ProviderContainer(
      overrides: [
        safeModeProvider.overrideWithValue(false),
        requestsProvider.overrideWithBuild(
          (_, _) => throw StateError('unexpected connection history read'),
        ),
        outboundIpProbeProvider.overrideWith(() => probe),
        coreHandlerProvider.overrideWithValue(CoreController.scoped(core)),
        routeTrackerProvider.overrideWithBuild(
          (_, _) => const RouteState(
            coreEpoch: 1,
            routeVersion: 1,
            hostEpoch: 1,
            proxied: true,
            synced: true,
            live: true,
          ),
        ),
      ],
    );
    addTearDown(container.dispose);
    container.read(runTimeProvider.notifier).value = 1000;
    await tester.pumpWidget(
      WidgetsApp(
        color: const Color(0xffffffff),
        builder: (_, _) => UncontrolledProviderScope(
          container: container,
          child: const SkyNativeView(),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(
      container.read(outboundIpProbeProvider).entryOf(skyRoutedOutbound).phase,
      ProbePhase.fresh,
    );
    expect(find.text('203.0.113.77'), findsOneWidget);
    verify(() => core.outboundIp(any())).called(1);
    expect(probe.watches, 1);
    await tester.pump(const Duration(seconds: 3));
    expect(probe.watches, 1);
    await tester.pumpWidget(
      WidgetsApp(
        color: const Color(0xffffffff),
        builder: (_, _) => UncontrolledProviderScope(
          container: container,
          child: SkyNativeView(snapshotOverride: () => _snapshot()),
        ),
      ),
    );
    await tester.pump();
    expect(probe.unwatches, 1);
    await tester.pumpWidget(
      WidgetsApp(
        color: const Color(0xffffffff),
        builder: (_, _) => UncontrolledProviderScope(
          container: container,
          child: const SkyNativeView(),
        ),
      ),
    );
    await tester.pump();
    expect(probe.watches, 2);
    container.read(runTimeProvider.notifier).value = null;
    await tester.pump();
    expect(probe.unwatches, 2);
    await tester.pump(const Duration(seconds: 3));
    verifyNever(() => core.outboundIp(any()));
    await tester.pumpWidget(const SizedBox());
    expect(probe.unwatches, 2);
  });
  testWidgets('late bridge starts once and failed lookup offers retry', (
    tester,
  ) async {
    await _prepare(tester);
    _restorePackageInfo();
    registerFallbackValue(const OutboundIpParams(timeout: 0));
    PackageInfo info(String version) => PackageInfo(
      appName: 'test',
      packageName: 'test',
      version: version,
      buildNumber: '1',
    );
    globalState.packageInfo = info('');
    final core = _MockCore();
    final probe = _RecordingProbe();
    var requests = 0;
    when(() => core.outboundIp(any())).thenAnswer((_) async {
      requests++;
      if (requests == 1) {
        return const OutboundIpResult(
          error: 'timeout',
          coreEpoch: 1,
          routeVersion: 1,
        );
      }
      return const OutboundIpResult(
        url: 'https://www.cloudflare.com/cdn-cgi/trace',
        body: 'ip=203.0.113.78\nloc=US\n',
        coreEpoch: 1,
        routeVersion: 1,
      );
    });
    final container = ProviderContainer(
      overrides: [
        safeModeProvider.overrideWithValue(false),
        requestsProvider.overrideWithBuild(
          (_, _) => throw StateError('unexpected connection history read'),
        ),
        outboundIpProbeProvider.overrideWith(() => probe),
        coreHandlerProvider.overrideWithValue(CoreController.scoped(core)),
        routeTrackerProvider.overrideWithBuild(
          (_, _) => const RouteState(
            coreEpoch: 1,
            routeVersion: 1,
            hostEpoch: 1,
            proxied: true,
            synced: true,
            live: true,
          ),
        ),
      ],
    );
    addTearDown(container.dispose);
    container.read(runTimeProvider.notifier).value = 1000;
    await tester.pumpWidget(
      WidgetsApp(
        color: const Color(0xffffffff),
        builder: (_, _) => UncontrolledProviderScope(
          container: container,
          child: SkyNativeView(snapshotOverride: () => _snapshot()),
        ),
      ),
    );
    await tester.pump();
    expect(probe.watches, 0);
    await tester.pumpWidget(
      WidgetsApp(
        color: const Color(0xffffffff),
        builder: (_, _) => UncontrolledProviderScope(
          container: container,
          child: const SkyNativeView(),
        ),
      ),
    );
    await tester.pump();
    expect(probe.watches, 0);
    expect(requests, 0);
    globalState.packageInfo = info('1');
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump();
    expect(probe.watches, 1);
    expect(
      container.read(outboundIpProbeProvider).entryOf(skyRoutedOutbound).phase,
      ProbePhase.failed,
      reason: 'requests=$requests',
    );
    expect(find.text('查询失败'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('sky-overview-refresh-exit')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('203.0.113.78'), findsOneWidget);
    expect(requests, 2);
    await tester.pumpWidget(const SizedBox());
    expect(probe.unwatches, 1);
  });

  testWidgets('safe mode never watches a real outbound probe', (tester) async {
    await _prepare(tester);
    _restorePackageInfo();
    registerFallbackValue(const OutboundIpParams(timeout: 0));
    globalState.packageInfo = PackageInfo(
      appName: 'test',
      packageName: 'test',
      version: '1',
      buildNumber: '1',
    );
    final core = _MockCore();
    final probe = _RecordingProbe();
    final container = ProviderContainer(
      overrides: [
        safeModeProvider.overrideWithValue(true),
        outboundIpProbeProvider.overrideWith(() => probe),
        coreHandlerProvider.overrideWithValue(CoreController.scoped(core)),
        routeTrackerProvider.overrideWithBuild(
          (_, _) => const RouteState(
            coreEpoch: 1,
            routeVersion: 1,
            hostEpoch: 1,
            proxied: true,
            synced: true,
            live: true,
          ),
        ),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      WidgetsApp(
        color: const Color(0xffffffff),
        builder: (_, _) => UncontrolledProviderScope(
          container: container,
          child: const SkyNativeView(),
        ),
      ),
    );
    await tester.pump(const Duration(seconds: 2));
    expect(probe.watches, 0);
    verifyNever(() => core.outboundIp(any()));
    await tester.pumpWidget(const SizedBox());
    expect(probe.unwatches, 0);
  });
}
