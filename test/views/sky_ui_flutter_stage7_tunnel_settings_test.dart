import 'dart:async';

import 'package:fl_clash/sky_preview_main.dart';
import 'package:fl_clash/views/sky_ui/flutter/models/sky_snapshot.dart';
import 'package:fl_clash/views/sky_ui/flutter/pages/sky_settings_page.dart';
import 'package:fl_clash/views/sky_ui/flutter/pages/sky_tunnel_page.dart';
import 'package:fl_clash/views/sky_ui/flutter/sky_native_view.dart';
import 'package:fl_clash/views/sky_ui/flutter/tokens/sky_theme.dart';
import 'package:fl_clash/views/sky_ui/flutter/widgets/sky_button.dart';
import 'package:fl_clash/views/sky_ui/flutter/widgets/sky_input.dart';
import 'package:fl_clash/views/sky_ui/flutter/widgets/sky_switch.dart';
import 'package:fl_clash/views/sky_ui/flutter/widgets/sky_toast.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

const _actions = [
  'refresh',
  'tunnelRefresh',
  'tunnelImport',
  'tunnelToggle',
  'tunnelDependency',
  'tunnelBind',
  'tunnelNic',
  'toggleSysProxy',
  'toggleTun',
  'settings',
  'flushDns',
  'runGc',
  'updateGeo',
  'openBackup',
  'openAbout',
  'checkUpdate',
];

Map<String, Object?> _snapshot({
  Map<String, Object?>? tunnel,
  List<String> actions = _actions,
  bool forcedIpv6 = false,
  List<Map<String, Object?>> logs = const [],
}) => {
  'actions': actions,
  'running': true,
  'activeProfileId': 'p1',
  'profiles': [
    {'id': 'p1', 'name': 'First profile'},
    {'id': 'p2', 'name': 'Second profile'},
  ],
  'mixedPort': 7890,
  'memMb': 42.5,
  'openLogs': true,
  'ipv6ForcedByTunnel': forcedIpv6,
  'logs': logs,
  'tunnel': tunnel ?? _configuredTunnel(),
};

Map<String, Object?> _configuredTunnel({
  String? profileId = 'p1',
  bool enabled = true,
  bool routes = false,
}) => {
  'profileId': profileId,
  'enabled': enabled,
  'routes': routes,
  'config': {
    'localIp': '10.0.0.2',
    'primaryDirectory': {'address': 'primary.example:51820'},
    'fallbackDirectories': [
      {'address': 'backup.example:51820'},
    ],
  },
  'interfaces': ['Ethernet', 'WLAN'],
  'nic': 'Ethernet',
  'status': {
    'running': true,
    'home': 'peer.example:51820',
    'lastReply': 1700000000000,
    'received': 1024,
    'sent': 2048,
    'directoryIndex': 0,
  },
};

void _viewport(WidgetTester tester, [Size size = const Size(1280, 960)]) {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
}

Widget _host(Widget child) => ProviderScope(
  child: WidgetsApp(
    color: const Color(0xffffffff),
    builder: (_, _) => SkyTheme(
      data: const SkyThemeData(),
      child: Overlay.wrap(
        child: SkyToastOverlay(child: SingleChildScrollView(child: child)),
      ),
    ),
  ),
);

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Finder _switch(String label) => find.byWidgetPredicate(
  (widget) => widget is SkySwitch && widget.label == label,
);

void main() {
  setUp(() {
    final previous = SharedPreferencesStorePlatform.instance;
    SharedPreferencesStorePlatform.instance =
        InMemorySharedPreferencesStore.empty();
    addTearDown(() => SharedPreferencesStorePlatform.instance = previous);
  });

  testWidgets(
    'tunnel reports unconfigured, unbound, connected and blocked states',
    (tester) async {
      _viewport(tester);
      final calls = <(String, Map<String, Object?>)>[];
      Object dispatch(String action, Map<String, Object?> args) {
        calls.add((action, args));
        return true;
      }

      Future<void> show(Map<String, Object?> tunnel) async {
        await tester.pumpWidget(
          _host(
            SkyTunnelPage(
              snapshot: SkySnapshotData.fromMap(_snapshot(tunnel: tunnel)),
              onDispatch: dispatch,
            ),
          ),
        );
        await tester.pumpAndSettle();
      }

      await show({});
      expect(find.text('未配置隧道'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('sky-current-destination')),
        findsNothing,
      );
      await show(_configuredTunnel(profileId: null));
      expect(find.text('未绑定配置'), findsOneWidget);
      await show(_configuredTunnel());
      expect(find.text('已连接'), findsOneWidget);
      expect(find.text('当前命中'), findsOneWidget);
      await show(_configuredTunnel(enabled: false, routes: true));
      expect(find.text('隧道关闭，代理流量已阻断。'), findsOneWidget);
      await _tap(tester, find.text('关闭扩展并恢复原入口'));
      expect(calls.last.$1, 'tunnelDependency');
      expect(calls.last.$2, {'enabled': false});
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('tunnel fits narrow and wide layouts', (tester) async {
    _viewport(tester);
    Offset heading(String label) => tester.getTopLeft(find.text(label));
    await tester.pumpWidget(
      _host(
        SkyTunnelPage(
          snapshot: SkySnapshotData.fromMap(_snapshot()),
          onDispatch: (_, _) => null,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(heading('链路状态').dy, heading('目录端点').dy);
    expect(heading('链路状态').dx, lessThan(heading('目录端点').dx));
    expect(tester.takeException(), isNull);
    tester.view.physicalSize = const Size(860, 800);
    await tester.pumpAndSettle();
    expect(heading('链路状态').dy, heading('目录端点').dy);
    tester.view.physicalSize = const Size(720, 800);
    await tester.pumpAndSettle();
    expect(heading('目录端点').dy, greaterThan(heading('链路状态').dy));
    expect(heading('目录端点').dx, heading('链路状态').dx);
    expect(tester.takeException(), isNull);
  });

  testWidgets('settings respects capabilities and forced IPv6', (tester) async {
    _viewport(tester);
    await tester.pumpWidget(
      _host(
        SkySettingsPage(
          snapshot: SkySnapshotData.fromMap(
            _snapshot(actions: [], forcedIpv6: true),
          ),
          onDispatch: (_, _) => null,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('外观与主题'), findsOneWidget);
    expect(find.byKey(const ValueKey('sky-current-destination')), findsNothing);
    for (final label in ['系统代理', '虚拟网卡', 'IPv6', '隐藏出口 IP', '内核日志记录']) {
      expect(tester.widget<SkySwitch>(_switch(label)).onChanged, isNull);
    }
    expect(find.text('当前 WireGuard 隧道配置启用了 IPv6'), findsOneWidget);
    await tester.pumpWidget(
      _host(
        SkySettingsPage(
          snapshot: SkySnapshotData.fromMap(
            _snapshot(actions: ['settings'], forcedIpv6: true),
          ),
          onDispatch: (_, _) => null,
        ),
      ),
    );
    await tester.pump();
    expect(tester.widget<SkySwitch>(_switch('IPv6')).onChanged, isNull);
    expect(tester.widget<SkySwitch>(_switch('隐藏出口 IP')).onChanged, isNotNull);
    expect(
      tester
          .widget<SkyButton>(find.widgetWithText(SkyButton, '打开备份管理'))
          .onPressed,
      isNull,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'tunnel controls dispatch binding, NIC, switches, refresh and import',
    (tester) async {
      _viewport(tester);
      final calls = <(String, Map<String, Object?>)>[];
      await tester.pumpWidget(
        _host(
          SkyTunnelPage(
            snapshot: SkySnapshotData.fromMap(_snapshot()),
            onDispatch: (action, args) {
              calls.add((action, args));
              return true;
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      await _tap(tester, find.byKey(const ValueKey('sky-tunnel-profile')));
      await _tap(tester, find.text('Second profile').last);
      expect(calls.last.$1, 'tunnelBind');
      expect(calls.last.$2, {'id': 'p2'});
      await _tap(tester, find.byKey(const ValueKey('sky-tunnel-nic')));
      await _tap(tester, find.text('WLAN').last);
      expect(calls.last.$1, 'tunnelNic');
      expect(calls.last.$2, {'name': 'WLAN'});
      await _tap(tester, _switch('WireGuard 隧道'));
      expect(calls.last.$1, 'tunnelToggle');
      expect(calls.last.$2, {'enabled': false});
      await _tap(tester, _switch('隧道路由扩展'));
      expect(calls.last.$1, 'tunnelDependency');
      expect(calls.last.$2, {'enabled': true});
      await _tap(tester, find.byKey(const ValueKey('sky-tunnel-refresh')));
      expect(calls.last.$1, 'tunnelRefresh');
      await _tap(tester, find.byKey(const ValueKey('sky-tunnel-import')));
      await _tap(tester, find.text('导入'));
      expect(find.text('请输入 JSON 配置'), findsOneWidget);
      final field = find.descendant(
        of: find.byKey(const ValueKey('sky-tunnel-json')),
        matching: find.byType(EditableText),
      );
      await tester.enterText(field, '{"localIp":"10.0.0.2"}');
      await _tap(tester, find.text('导入'));
      expect(calls.last.$1, 'tunnelImport');
      expect(calls.last.$2, {'json': '{"localIp":"10.0.0.2"}'});
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('settings edits network values and invokes maintenance actions', (
    tester,
  ) async {
    _viewport(tester);
    final calls = <(String, Map<String, Object?>)>[];
    var web = 0;
    var home = 0;
    await tester.pumpWidget(
      _host(
        SkySettingsPage(
          snapshot: SkySnapshotData.fromMap(_snapshot()),
          onDispatch: (action, args) {
            calls.add((action, args));
            return true;
          },
          onOpenWebView: () => web++,
          onOpenHome: () => home++,
        ),
      ),
    );
    await tester.pumpAndSettle();
    for (final entry in {
      '系统代理': 'toggleSysProxy',
      '虚拟网卡': 'toggleTun',
    }.entries) {
      await _tap(tester, _switch(entry.key));
      expect(calls.last.$1, entry.value);
      expect(calls.last.$2, isEmpty);
    }
    calls.clear();
    final port = find.descendant(
      of: find.byKey(const ValueKey('sky-settings-port')),
      matching: find.byType(EditableText),
    );
    await tester.ensureVisible(port);
    await tester.enterText(port, '65536');
    await _tap(tester, find.text('应用'));
    expect(find.text('请输入 1–65535 之间的整数'), findsOneWidget);
    expect(calls, isEmpty);
    await tester.enterText(port, '12345');
    await _tap(tester, find.text('应用'));
    expect(calls.last.$1, 'settings');
    expect(calls.last.$2, {'key': 'mixedPort', 'value': 12345});
    final dns = find.byWidgetPredicate(
      (widget) => widget is SkySelect<String> && widget.label == 'DNS 模式',
    );
    await _tap(tester, dns);
    await _tap(tester, find.text('fake-ip').last);
    expect(calls.last.$2, {'key': 'dnsMode', 'value': 'fake-ip'});
    for (final entry in {'隐藏出口 IP': 'hideIp', '内核日志记录': 'openLogs'}.entries) {
      await _tap(tester, _switch(entry.key));
      expect(calls.last.$2['key'], entry.value);
    }
    for (final entry in {
      '立即清空': 'flushDns',
      '释放内存': 'runGc',
      '检查并更新': 'updateGeo',
      '打开备份管理': 'openBackup',
      '关于': 'openAbout',
      '检查更新': 'checkUpdate',
    }.entries) {
      await _tap(tester, find.text(entry.key));
      expect(calls.last.$1, entry.value);
    }
    await _tap(tester, find.text('对比 WebView2 原版'));
    await _tap(tester, find.text('经典界面'));
    expect((web, home), (1, 1));
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'port supports Enter and synchronizes external updates after focus loss',
    (tester) async {
      _viewport(tester);
      var data = _snapshot();
      late StateSetter update;
      final calls = <(String, Map<String, Object?>)>[];
      await tester.pumpWidget(
        _host(
          StatefulBuilder(
            builder: (_, setState) {
              update = setState;
              return SkySettingsPage(
                snapshot: SkySnapshotData.fromMap(data),
                onDispatch: (action, args) {
                  calls.add((action, args));
                  return true;
                },
              );
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      final port = find.descendant(
        of: find.byKey(const ValueKey('sky-settings-port')),
        matching: find.byType(EditableText),
      );
      await tester.ensureVisible(port);
      await tester.tap(port);
      await tester.enterText(port, '3000');
      update(() => data = {...data, 'mixedPort': 4000});
      await tester.pump();
      expect(tester.widget<EditableText>(port).controller.text, '3000');
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(calls.last.$2, {'key': 'mixedPort', 'value': 3000});
      await tester.enterText(port, '3001');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
      expect(calls.last.$2, {'key': 'mixedPort', 'value': 3001});
      tester.binding.focusManager.primaryFocus?.unfocus();
      await tester.pump();
      expect(tester.widget<EditableText>(port).controller.text, '4000');
    },
  );
  testWidgets('settings appearance supports black theme and keyboard swatch', (
    tester,
  ) async {
    _viewport(tester);
    final container = ProviderContainer();
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: WidgetsApp(
          color: const Color(0xffffffff),
          builder: (_, _) => SkyTheme(
            data: const SkyThemeData(),
            child: Overlay.wrap(
              child: SingleChildScrollView(
                child: SkySettingsPage(
                  snapshot: SkySnapshotData.fromMap(_snapshot()),
                  onDispatch: (_, _) => null,
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await _tap(tester, find.text('纯黑'));
    expect(container.read(skyAppearanceProvider).theme, 'black');
    final swatch = find.byKey(const ValueKey('sky-accent-rose'));
    final target = find
        .descendant(of: swatch, matching: find.byType(GestureDetector))
        .first;
    Focus.of(tester.element(target)).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pump();
    expect(container.read(skyAppearanceProvider).accent, 'rose');
    for (final label in ['Dock 模糊', '紧凑模式']) {
      await _tap(tester, _switch(label));
    }
    expect(container.read(skyAppearanceProvider).dockBlur, isTrue);
    expect(container.read(skyAppearanceProvider).compact, isTrue);
  });

  testWidgets('import and maintenance guard pending calls and surface errors', (
    tester,
  ) async {
    _viewport(tester);
    final pendingImport = Completer<Object?>();
    var imports = 0;
    await tester.pumpWidget(
      _host(
        SkyTunnelPage(
          snapshot: SkySnapshotData.fromMap(_snapshot()),
          onDispatch: (action, args) {
            if (action == 'tunnelImport') {
              imports++;
              return pendingImport.future;
            }
            return true;
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    await _tap(tester, find.byKey(const ValueKey('sky-tunnel-import')));
    final field = find.descendant(
      of: find.byKey(const ValueKey('sky-tunnel-json')),
      matching: find.byType(EditableText),
    );
    await tester.enterText(field, '{}');
    await _tap(tester, find.text('导入'));
    expect(imports, 1);
    expect(
      tester
          .widget<SkyButton>(find.widgetWithText(SkyButton, '导入中…'))
          .onPressed,
      isNull,
    );
    pendingImport.completeError(StateError('import failed'));
    await tester.pumpAndSettle();
    expect(find.text('import failed'), findsOneWidget);
    expect(find.byKey(const ValueKey('sky-tunnel-json')), findsOneWidget);
    await _tap(tester, find.text('取消'));
    final pendingGc = Completer<Object?>();
    var gcCalls = 0;
    await tester.pumpWidget(
      _host(
        SkySettingsPage(
          snapshot: SkySnapshotData.fromMap(_snapshot()),
          onDispatch: (action, args) {
            if (action == 'runGc') {
              gcCalls++;
              return pendingGc.future;
            }
            return true;
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    await _tap(tester, find.text('释放内存'));
    expect(gcCalls, 1);
    expect(
      tester
          .widget<SkyButton>(find.widgetWithText(SkyButton, '释放内存'))
          .onPressed,
      isNull,
    );
    pendingGc.completeError(StateError('gc failed'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.textContaining('gc failed'), findsOneWidget);
    expect(
      tester
          .widget<SkyButton>(find.widgetWithText(SkyButton, '释放内存'))
          .onPressed,
      isNotNull,
    );
  });
  testWidgets('settings logs drawer receives updated snapshot', (tester) async {
    _viewport(tester);
    var data = _snapshot(
      logs: [
        {'time': '12:00', 'lv': 'info', 'msg': 'first log'},
      ],
    );
    late StateSetter update;
    await tester.pumpWidget(
      _host(
        StatefulBuilder(
          builder: (_, setState) {
            update = setState;
            return SkySettingsPage(
              snapshot: SkySnapshotData.fromMap(data),
              onDispatch: (_, _) => null,
            );
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    await _tap(tester, find.text('查看日志'));
    expect(find.textContaining('first log'), findsOneWidget);
    update(
      () => data = _snapshot(
        logs: [
          {'time': '12:01', 'lv': 'info', 'msg': 'new log'},
        ],
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('new log'), findsOneWidget);
    await tester.tap(find.bySemanticsLabel('关闭日志'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
  testWidgets(
    'native view mounts both new destinations and polls their snapshots',
    (tester) async {
      _viewport(tester);
      final calls = <(String, Map<String, Object?>)>[];
      final pending = Completer<Object?>();
      await tester.pumpWidget(
        ProviderScope(
          child: WidgetsApp(
            color: const Color(0xffffffff),
            builder: (_, _) => SkyNativeView(
              snapshotOverride: _snapshot,
              onDispatchOverride: (action, args) {
                calls.add((action, args));
                if (action == 'refresh' &&
                    args['page'] == 'tunnel' &&
                    !pending.isCompleted) {
                  return pending.future;
                }
                return true;
              },
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('sky-nav-tunnel')));
      await tester.pump();
      expect(find.byType(SkyTunnelPage), findsOneWidget);
      int tunnelPolls() => calls
          .where((call) => call.$1 == 'refresh' && call.$2['page'] == 'tunnel')
          .length;
      expect(tunnelPolls(), 1);
      await tester.pump(const Duration(seconds: 2));
      expect(tunnelPolls(), 1);
      pending.complete(true);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(tunnelPolls(), 2);
      await tester.tap(find.byKey(const ValueKey('sky-nav-settings')));
      await tester.pump();
      expect(find.byType(SkySettingsPage), findsOneWidget);
      expect(
        calls.any(
          (call) => call.$1 == 'refresh' && call.$2['page'] == 'settings',
        ),
        isTrue,
      );
      await tester.pumpWidget(const SizedBox());
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets('preview opens the tunnel and settings pages', (tester) async {
    _viewport(tester);
    await tester.pumpWidget(const ProviderScope(child: SkyPreviewApp()));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('sky-nav-activity')));
    await tester.pump();
    await _tap(tester, find.text('DNS 查询'));
    expect(find.text('example.com'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('sky-nav-tunnel')));
    await tester.pump();
    expect(find.byType(SkyTunnelPage), findsOneWidget);
    final tunnelSwitch = _switch('WireGuard 隧道');
    final originalTunnel = tester.widget<SkySwitch>(tunnelSwitch).value;
    await _tap(tester, tunnelSwitch);
    expect(tester.widget<SkySwitch>(tunnelSwitch).value, !originalTunnel);
    await _tap(tester, find.byKey(const ValueKey('sky-tunnel-import')));
    final jsonField = find.descendant(
      of: find.byKey(const ValueKey('sky-tunnel-json')),
      matching: find.byType(EditableText),
    );
    expect(tester.widget<EditableText>(jsonField).maxLines, isNull);
    await tester.enterText(jsonField, '{"localIp":"10.0.0.8"}');
    await _tap(tester, find.text('导入'));
    expect(find.text('目录需要有效的 HTTPS 地址或主机端点'), findsOneWidget);
    await tester.enterText(
      jsonField,
      '{\n"localIp":"10.0.0.8",\n"primaryDirectory":{"address":"example.org:51820"}\n}',
    );
    await _tap(tester, find.text('导入'));
    expect(find.text('10.0.0.8'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('sky-nav-settings')));
    await tester.pump();
    expect(find.byType(SkySettingsPage), findsOneWidget);
    final port = find.descendant(
      of: find.byKey(const ValueKey('sky-settings-port')),
      matching: find.byType(EditableText),
    );
    await tester.ensureVisible(port);
    await tester.enterText(port, '8888');
    await _tap(tester, find.text('应用'));
    expect(find.textContaining('127.0.0.1:8888'), findsOneWidget);
    final beforeGc =
        find.textContaining('当前内存占用').evaluate().single.widget as Text;
    await _tap(tester, find.text('释放内存'));
    final afterGc =
        find.textContaining('当前内存占用').evaluate().single.widget as Text;
    expect(afterGc.data, isNot(beforeGc.data));
    await _tap(tester, find.text('立即清空'));
    await tester.tap(find.byKey(const ValueKey('sky-nav-activity')));
    await tester.pump();
    await _tap(tester, find.text('DNS 查询'));
    expect(find.text('example.com'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    expect(tester.takeException(), isNull);
  });
}
