import 'dart:async';

import 'package:fl_clash/sky_preview_main.dart';
import 'package:fl_clash/views/sky_ui/flutter/models/sky_snapshot.dart';
import 'package:fl_clash/views/sky_ui/flutter/pages/sky_overview_page.dart';
import 'package:fl_clash/views/sky_ui/flutter/pages/sky_settings_page.dart';
import 'package:fl_clash/views/sky_ui/flutter/pages/sky_tunnel_page.dart';
import 'package:fl_clash/views/sky_ui/flutter/sky_native_view.dart';
import 'package:fl_clash/views/sky_ui/flutter/tokens/sky_theme.dart';
import 'package:fl_clash/views/sky_ui/flutter/widgets/sky_button.dart';
import 'package:fl_clash/views/sky_ui/flutter/widgets/sky_card.dart';
import 'package:fl_clash/views/sky_ui/flutter/widgets/sky_chip.dart';
import 'package:fl_clash/views/sky_ui/flutter/widgets/sky_icons.dart';
import 'package:fl_clash/views/sky_ui/flutter/widgets/sky_input.dart';
import 'package:fl_clash/views/sky_ui/flutter/widgets/sky_switch.dart';
import 'package:fl_clash/views/sky_ui/flutter/widgets/sky_toast.dart';
import 'package:flutter/rendering.dart';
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
    'lastReply': DateTime.now().millisecondsSinceEpoch,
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
  setUpAll(() async {
    final font = FontLoader('SkyInter')
      ..addFont(rootBundle.load('design/sky-ui/Inter-Variable.ttf'));
    await font.load();
  });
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
      expect(find.text('未配置隧道'), findsWidgets);
      expect(find.text('导入私有 JSON 后显示目录端点。'), findsOneWidget);
      expect(find.text('未配置备用目录 · 网卡切换时重绑活动目录'), findsOneWidget);
      SkyChip policyChip(String label) =>
          tester.widget<SkyChip>(find.widgetWithText(SkyChip, label));
      expect(policyChip('待启用').tone, SkyChipTone.neutral);
      expect(
        find.byKey(const ValueKey('sky-current-destination')),
        findsNothing,
      );
      await show(_configuredTunnel(profileId: null));
      expect(find.text('未绑定配置'), findsWidgets);
      expect(find.textContaining('活动配置'), findsOneWidget);
      await show({..._configuredTunnel(), 'status': {}});
      expect(policyChip('无活动目录').tone, SkyChipTone.warn);
      await show(_configuredTunnel());
      expect(find.text('已连通'), findsOneWidget);
      expect(find.text('当前命中'), findsOneWidget);
      expect(find.text('容灾策略'), findsOneWidget);
      expect(find.text('主目录超时自动切换备用 · 网卡切换时重绑活动目录'), findsOneWidget);
      expect(policyChip('已生效').tone, SkyChipTone.accent);
      expect(find.text('切换网卡会自动重绑并重新发现对端。'), findsOneWidget);
      expect(find.text('连接家庭路由器，建立加密链路。'), findsOneWidget);
      expect(find.text('将绑定配置的代理流量送入隧道，隧道关闭时阻断。'), findsOneWidget);
      Finder icon(SkyIcons glyph) => find.byWidgetPredicate(
        (widget) => widget is SkyIcon && widget.icon == glyph,
      );
      expect(icon(SkyIcons.sliders), findsOneWidget);
      expect(icon(SkyIcons.tunnelFilled), findsOneWidget);
      await show(_configuredTunnel(enabled: false, routes: true));
      expect(find.text('隧道关闭，代理流量已阻断。'), findsOneWidget);
      expect(icon(SkyIcons.alert), findsOneWidget);
      await _tap(tester, find.text('关闭扩展并恢复原入口'));
      expect(calls.last.$1, 'tunnelDependency');
      expect(calls.last.$2, {'enabled': false});
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('NIC tile shows traffic as the primary value after a reply', (
    tester,
  ) async {
    _viewport(tester);
    final tunnel = _configuredTunnel();
    final connected = tunnel['status']! as Map<String, Object?>;
    Future<void> show(Map<String, Object?> status) async {
      await tester.pumpWidget(
        _host(
          SkyTunnelPage(
            snapshot: SkySnapshotData.fromMap(
              _snapshot(tunnel: {...tunnel, 'status': status}),
            ),
            onDispatch: (_, _) => null,
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    final nicTile = find.byKey(const ValueKey('sky-tunnel-fact-网卡状态'));
    List<Text> nicText() => tester
        .widgetList<Text>(
          find.descendant(of: nicTile, matching: find.byType(Text)),
        )
        .toList();

    const traffic = '↓\u00a01.0\u00a0KB · ↑\u00a02.0\u00a0KB';
    await show(connected);
    expect(find.widgetWithText(SkyChip, '已连通'), findsOneWidget);
    final connectedText = nicText();
    expect(connectedText.map((text) => text.data), ['网卡状态', traffic]);
    expect(
      connectedText[1].style!.fontFeatures,
      contains(const FontFeature.tabularFigures()),
    );

    await show({...connected, 'running': false});
    expect(find.widgetWithText(SkyChip, '网卡未运行'), findsOneWidget);
    expect(nicText().map((text) => text.data), ['网卡状态', '网卡未运行', traffic]);
    await show({...connected, 'errorCode': 'EIO'});
    expect(find.widgetWithText(SkyChip, '已连通'), findsOneWidget);
    expect(nicText().map((text) => text.data), ['网卡状态', traffic]);
  });

  testWidgets('Overview and Tunnel agree during directory and interface failures', (
    tester,
  ) async {
    _viewport(tester);
    const traffic = '↓\u00a01.0\u00a0KB · ↑\u00a02.0\u00a0KB';
    final tunnel = _configuredTunnel();
    final status = tunnel['status']! as Map<String, Object?>;
    for (final (running, error, label) in [
      (true, 'directoryLookupFailed', '已连通'),
      (false, 'directoryLookupFailed', '网卡未运行'),
      (false, 'interfaceBindFailed', '网卡绑定失败'),
    ]) {
      final snapshot = SkySnapshotData.fromMap(_snapshot(tunnel: {
        ...tunnel,
        'status': {...status, 'running': running, 'errorCode': error},
      }));
      for (final page in [
        SkyOverviewPage(snapshot: snapshot, onDispatch: (_, _) {}, onOpenTunnel: () {}),
        SkyTunnelPage(snapshot: snapshot, onDispatch: (_, _) => null),
      ]) {
        await tester.pumpWidget(_host(page));
        await tester.pump();
        expect(find.widgetWithText(SkyChip, label), findsOneWidget);
        final visible = running ? findsOneWidget : findsNothing;
        expect(find.textContaining('peer.example:51820'), visible);
        final showsHistoricalTraffic =
            page is SkyTunnelPage && label == '网卡未运行';
        expect(
          find.textContaining(traffic),
          showsHistoricalTraffic ? findsOneWidget : visible,
        );
        expect(find.textContaining('目录查询失败'), visible);
      }
    }
  });

  testWidgets('stale replies show waiting while retaining historical traffic', (tester) async {
    _viewport(tester);
    final tunnel = _configuredTunnel();
    final status = tunnel['status']! as Map<String, Object?>;
    await tester.pumpWidget(
      _host(
        SkyTunnelPage(
          snapshot: SkySnapshotData.fromMap(_snapshot(tunnel: {
            ...tunnel,
            'status': {...status, 'lastReply': DateTime.now().millisecondsSinceEpoch - 120000},
          })),
          onDispatch: (_, _) => null,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.widgetWithText(SkyChip, '等待回包'), findsOneWidget);
    expect(find.widgetWithText(SkyChip, '已连通'), findsNothing);
    expect(find.text('↓\u00a01.0\u00a0KB · ↑\u00a02.0\u00a0KB'), findsOneWidget);
  });

  testWidgets('asynchronous maintenance reports acceptance, not completion', (tester) async {
    _viewport(tester);
    await tester.pumpWidget(_host(SkyTunnelPage(
      snapshot: SkySnapshotData.fromMap(_snapshot()),
      onDispatch: (_, _) => true,
    )));
    await tester.pumpAndSettle();
    await _tap(tester, find.byKey(const ValueKey('sky-tunnel-refresh')));
    expect(find.text('已请求刷新对端'), findsOneWidget);
    expect(find.text('已刷新对端'), findsNothing);
    await tester.pumpWidget(_host(SkySettingsPage(
      snapshot: SkySnapshotData.fromMap(_snapshot()),
      onDispatch: (_, _) => true,
    )));
    await tester.pumpAndSettle();
    final geoButton = find.byKey(const ValueKey('sky-settings-updateGeo'));
    expect(
      find.descendant(of: geoButton, matching: find.text('检查更新')),
      findsOneWidget,
    );
    await _tap(tester, geoButton);
    expect(find.text('已开始更新 Geo 数据库'), findsOneWidget);
    expect(find.text('Geo 数据库更新完成'), findsNothing);
  });

  testWidgets('tunnel layout follows the available page width', (tester) async {
    _viewport(tester);
    final page = SkyTunnelPage(
      snapshot: SkySnapshotData.fromMap(_snapshot()),
      onDispatch: (_, _) => null,
    );
    Rect label(String text) => tester.getRect(find.text(text));
    Rect panel(String title) => tester.getRect(
      find.ancestor(of: find.text(title), matching: find.byType(SkyCard)),
    );
    for (final width in [
      1104.0,
      981.0,
      980.0,
      861.0,
      860.0,
      601.0,
      600.0,
      421.0,
      420.0,
      381.0,
      380.0,
      320.0,
    ]) {
      await tester.pumpWidget(
        _host(
          Align(
            alignment: Alignment.topLeft,
            child: SizedBox(width: width, child: page),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: 'page width $width');
      final binding = tester.getRect(
        find.byKey(const ValueKey('sky-tunnel-profile')),
      );
      final refresh = tester.getRect(
        find.byKey(const ValueKey('sky-tunnel-refresh')),
      );
      final stage = label('发现目录');
      if (width > 980) {
        expect(binding.right, lessThan(stage.left));
        expect(stage.right, lessThan(refresh.left));
        expect(refresh.top, lessThan(binding.bottom));
      } else if (width > 600) {
        expect(binding.right, lessThan(refresh.left));
        expect(stage.top, greaterThan(binding.bottom));
        expect(stage.top, greaterThan(refresh.bottom));
      } else {
        expect(stage.top, greaterThan(binding.bottom));
        expect(refresh.top, greaterThan(stage.bottom));
      }
      final link = panel('链路状态');
      final endpoints = panel('目录端点');
      if (width > 860) {
        expect(link.top, endpoints.top);
        expect(link.bottom, endpoints.bottom);
        expect(link.width, endpoints.width);
        expect(endpoints.left - link.right, closeTo(14, .01));
      } else {
        expect(endpoints.top, greaterThan(link.bottom));
        expect(endpoints.left, link.left);
        expect(endpoints.width, link.width);
      }
      final primary = label('主目录');
      final address = label('primary.example:51820');
      final endpointWidth = width > 860 ? (width - 14) / 2 : width;
      if (endpointWidth <= 420) {
        expect(address.top, greaterThanOrEqualTo(primary.bottom));
      } else {
        expect(address.left, greaterThan(primary.right));
        expect(label('当前命中').left, greaterThan(address.left));
      }
      Rect fact(String title) =>
          tester.getRect(find.byKey(ValueKey('sky-tunnel-fact-$title')));
      final local = fact('本机 WG 地址');
      final peer = fact('已发现对端');
      final reply = fact('最近回包');
      final nic = fact('网卡状态');
      if (width > 380) {
        expect(local.top, peer.top);
        expect(reply.top, nic.top);
        expect(peer.left, greaterThan(local.right));
        expect(nic.left, greaterThan(reply.right));
        expect(reply.top, greaterThan(local.bottom));
      } else {
        expect([peer.left, reply.left, nic.left], everyElement(local.left));
        expect(peer.top, greaterThan(local.bottom));
        expect(reply.top, greaterThan(peer.bottom));
        expect(nic.top, greaterThan(reply.bottom));
      }
    }
  });

  testWidgets('desktop tunnel keeps peer and traffic values on one line', (
    tester,
  ) async {
    _viewport(tester, const Size(1266, 814));
    final tunnel = _configuredTunnel();
    final status = tunnel['status']! as Map<String, Object?>;
    await tester.pumpWidget(
      ProviderScope(
        child: WidgetsApp(
          color: const Color(0xffffffff),
          builder: (_, _) => SkyNativeView(
            snapshotOverride: () => _snapshot(
              tunnel: {
                ...tunnel,
                'status': {
                  ...status,
                  'home': 'wg.example.net:51820',
                  'received': 659030016,
                  'sent': 103075020,
                },
              },
            ),
            onDispatchOverride: (_, _) => null,
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('sky-nav-tunnel')));
    await tester.pump();
    final nicLabel = tester.getRect(find.text('物理网卡'));
    final nic = tester.getRect(find.byKey(const ValueKey('sky-tunnel-nic')));
    final help = tester.getRect(find.text('切换网卡会自动重绑并重新发现对端。'));
    final rightFact = tester.getRect(
      find.byKey(const ValueKey('sky-tunnel-fact-网卡状态')),
    );
    expect(nic.left, greaterThan(nicLabel.right));
    expect(nic.right, closeTo(rightFact.right, 0.1));
    expect(help.left, closeTo(nicLabel.left, 0.1));
    expect(help.top, greaterThan(nic.bottom));
    for (final value in [
      'wg.example.net:51820',
      '↓\u00a0628.5\u00a0MB · ↑\u00a098.3\u00a0MB',
    ]) {
      final paragraph = tester.renderObject<RenderParagraph>(
        find.descendant(of: find.text(value), matching: find.byType(RichText)),
      );
      expect(
        paragraph.getBoxesForSelection(
          TextSelection(baseOffset: 0, extentOffset: value.length),
        ),
        hasLength(1),
        reason: value,
      );
      expect(paragraph.didExceedMaxLines, isFalse, reason: value);
      expect(
        tester.getRect(find.text(value)).width,
        closeTo(paragraph.size.width, 0.01),
        reason: value,
      );
    }
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
  });

  testWidgets('tunnel facts fit at large text size on a narrow screen', (tester) async {
    _viewport(tester, const Size(320, 800));
    await tester.pumpWidget(
      _host(
        MediaQuery(
          data: const MediaQueryData(size: Size(320, 800), textScaler: TextScaler.linear(1.6)),
          child: SkyTunnelPage(
            snapshot: SkySnapshotData.fromMap(_snapshot()),
            onDispatch: (_, _) => null,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(tester.getTopLeft(find.text('peer.example:51820')).dy,
        greaterThan(tester.getBottomLeft(find.text('已发现对端')).dy));
  });

  testWidgets('blocked tunnel respects missing capabilities on mobile', (
    tester,
  ) async {
    _viewport(tester, const Size(320, 800));
    await tester.pumpWidget(
      _host(
        SkyTunnelPage(
          snapshot: SkySnapshotData.fromMap(
            _snapshot(
              actions: [],
              tunnel: _configuredTunnel(enabled: false, routes: true),
            ),
          ),
          onDispatch: (_, _) => fail('unexpected tunnel action'),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    for (final key in ['sky-tunnel-profile', 'sky-tunnel-nic']) {
      final select = tester.widget<SkySelect<String>>(
        find.byKey(ValueKey(key)),
      );
      expect(select.onChanged, isNull);
    }
    for (final label in ['刷新对端', '导入 JSON 配置', '关闭扩展并恢复原入口']) {
      final button = tester.widget<SkyButton>(
        find.widgetWithText(SkyButton, label),
      );
      expect(button.onPressed, isNull);
    }
    for (final label in ['WireGuard 隧道', '隧道路由扩展']) {
      expect(tester.widget<SkySwitch>(_switch(label)).onChanged, isNull);
    }
    final warning = tester.getRect(find.text('隧道关闭，代理流量已阻断。'));
    expect(
      warning.top,
      greaterThan(tester.getBottomLeft(find.text('导入 JSON 配置')).dy),
    );
    expect(warning.bottom, lessThan(tester.getTopLeft(find.text('链路状态')).dy));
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
      var tunnel = _configuredTunnel();
      var activeProfileId = 'p1';
      Future<void> confirm(
        Map<String, Object?> changes, {
        String? active,
      }) async {
        tunnel = {...tunnel, ...changes};
        if (active != null) activeProfileId = active;
        await tester.pumpWidget(
          _host(
            SkyTunnelPage(
              snapshot: SkySnapshotData.fromMap({
                ..._snapshot(tunnel: tunnel),
                'activeProfileId': activeProfileId,
              }),
              onDispatch: (action, args) {
                calls.add((action, args));
                return true;
              },
            ),
          ),
        );
        await tester.pumpAndSettle();
      }

      await confirm({});
      await _tap(tester, find.byKey(const ValueKey('sky-tunnel-profile')));
      await _tap(tester, find.text('Second profile').last);
      expect(calls.last.$1, 'tunnelBind');
      expect(calls.last.$2, {'id': 'p2'});
      final nic = find.byKey(const ValueKey('sky-tunnel-nic'));
      expect(tester.widget<SkySelect<String>>(nic).onChanged, isNull);
      await confirm({'profileId': 'p2'}, active: 'p2');
      await _tap(tester, nic);
      await _tap(tester, find.text('WLAN').last);
      expect(calls.last.$1, 'tunnelNic');
      expect(calls.last.$2, {'name': 'WLAN'});
      await confirm({'nic': 'WLAN'});
      await _tap(tester, _switch('WireGuard 隧道'));
      expect(calls.last.$1, 'tunnelToggle');
      expect(calls.last.$2, {'enabled': false});
      await confirm({'enabled': false});
      await _tap(tester, _switch('隧道路由扩展'));
      expect(calls.last.$1, 'tunnelDependency');
      expect(calls.last.$2, {'enabled': true});
      await confirm({'enabled': true, 'routes': true});
      await _tap(tester, find.byKey(const ValueKey('sky-tunnel-refresh')));
      expect(calls.last.$1, 'tunnelRefresh');
      await _tap(tester, find.byKey(const ValueKey('sky-tunnel-import')));
      await _tap(tester, find.text('导入'));
      expect(find.text('请输入 JSON 配置'), findsOneWidget);
      final field = find.descendant(
        of: find.byKey(const ValueKey('sky-tunnel-json')),
        matching: find.byType(EditableText),
      );
      final before = calls.length;
      await tester.enterText(field, '{"privateKey":"test-marker",');
      await _tap(tester, find.text('导入'));
      expect(calls, hasLength(before));
      expect(find.byKey(const ValueKey('sky-tunnel-json')), findsOneWidget);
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
    var state = {..._snapshot(), 'systemProxy': false, 'tun': true};
    Future<void> confirm(Map<String, Object?> patch) async {
      state = {...state, ...patch};
      await tester.pumpWidget(
        _host(
          SkySettingsPage(
            snapshot: SkySnapshotData.fromMap(state),
            onDispatch: (action, args) {
              calls.add((action, args));
              return true;
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    await confirm({});
    for (final (label, action, field, enabled) in [
      ('系统代理', 'toggleSysProxy', 'systemProxy', true),
      ('虚拟网卡', 'toggleTun', 'tun', false),
    ]) {
      await _tap(tester, _switch(label));
      expect(calls.last.$1, action);
      expect(calls.last.$2, {'enabled': enabled});
      await confirm({field: enabled});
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
    await confirm({'mixedPort': 12345});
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
      'flushDns': '立即清空',
      'runGc': '释放内存',
      'updateGeo': '检查更新',
      'openBackup': '打开备份管理',
      'openAbout': '关于',
      'checkUpdate': '检查更新',
    }.entries) {
      final button = find.byKey(ValueKey('sky-settings-${entry.key}'));
      expect(
        find.descendant(of: button, matching: find.text(entry.value)),
        findsOneWidget,
      );
      await _tap(tester, button);
      expect(calls.last.$1, entry.key);
    }
    expect(find.text('界面切换'), findsNothing);
    expect(find.text('对比 WebView2 原版'), findsNothing);
    expect(find.text('经典界面'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('TUN rollback leaves the settings switch available', (tester) async {
    _viewport(tester);
    var data = {..._snapshot(), 'tun': false};
    var calls = 0;
    late StateSetter update;
    await tester.pumpWidget(
      _host(
        StatefulBuilder(
          builder: (_, setState) {
            update = setState;
            return SkySettingsPage(
              snapshot: SkySnapshotData.fromMap(data),
              onDispatch: (action, args) {
                if (action == 'toggleTun') {
                  calls++;
                  update(() => data = {...data, 'tun': true});
                  update(() => data = {...data, 'tun': false});
                }
                return true;
              },
            );
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    final tun = _switch('虚拟网卡');
    await _tap(tester, tun);
    expect(calls, 1);
    expect(tester.widget<SkySwitch>(tun).value, isFalse);
    expect(tester.widget<SkySwitch>(tun).onChanged, isNotNull);
    await tester.pump(const Duration(seconds: 11));
    expect(find.text('未确认目标状态，正在等待最新快照重新同步'), findsNothing);
    await _tap(tester, tun);
    expect(calls, 2);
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
      update(() => data = {...data, 'mixedPort': 3001});
      await tester.pump();
      tester.binding.focusManager.primaryFocus?.unfocus();
      await tester.pump();
      expect(tester.widget<EditableText>(port).controller.text, '3000');
      expect(calls, isEmpty);

      await tester.tap(port);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(calls.single.$1, 'settings');
      expect(calls.single.$2, {'key': 'mixedPort', 'value': 3000});
      update(() => data = {...data, 'mixedPort': 3000});
      await tester.pumpAndSettle();

      await tester.tap(port);
      update(() => data = {...data, 'mixedPort': 3001});
      await tester.pump();
      tester.binding.focusManager.primaryFocus?.unfocus();
      await tester.pump();
      expect(tester.widget<EditableText>(port).controller.text, '3001');
      expect(calls, hasLength(1));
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
    final dns = find.byWidgetPredicate(
      (w) => w is SkySelect<String> && w.label == 'DNS 模式',
    );
    await _tap(tester, dns);
    await _tap(tester, find.text('normal').last);
    expect((tester.widget(dns) as SkySelect<String>).value, 'normal');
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
