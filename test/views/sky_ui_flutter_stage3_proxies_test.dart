import 'package:fl_clash/sky_preview_main.dart';
import 'package:fl_clash/views/sky_ui/flutter/models/sky_snapshot.dart';
import 'package:fl_clash/views/sky_ui/flutter/pages/sky_proxies_page.dart';
import 'package:fl_clash/views/sky_ui/flutter/sky_native_view.dart';
import 'package:fl_clash/views/sky_ui/flutter/tokens/sky_theme.dart';
import 'package:fl_clash/views/sky_ui/flutter/widgets/sky_button.dart';
import 'package:fl_clash/views/sky_ui/flutter/widgets/sky_icons.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

const _ip = '203.0.113.8';
const _testKey = 'sky-proxies-test-group';
const _bestKey = 'sky-proxies-auto-best';

Map<String, Object?> _snapshot({
  String group = 'Proxy',
  bool running = true,
  bool safeMode = false,
  bool hideIp = false,
  bool testing = false,
  num? resolvedDelay = 39,
  num? directDelay = 153,
  String? ip = _ip,
  String phase = 'fresh',
}) => {
  'running': running,
  'safeMode': safeMode,
  'groupName': group,
  'exitIp': ip,
  'exitPhase': phase,
  'hideIp': hideIp,
  'favorites': ['West'],
  'groups': [
    {
      'name': 'Proxy',
      'type': 'Selector',
      'now': 'West',
      'all': [
        {'name': 'Auto', 'proto': 'URLTest', 'isGroup': true},
        {'name': 'West', 'proto': 'VLESS', 'mult': '2×', 'delay': directDelay},
        {'name': 'Offline', 'proto': 'Trojan', 'delay': 0},
      ],
    },
    {
      'name': 'Auto',
      'type': 'URLTest',
      'now': 'Nested',
      'all': [
        {'name': 'Nested', 'proto': 'URLTest', 'isGroup': true},
      ],
    },
    {
      'name': 'Nested',
      'type': 'URLTest',
      'now': 'Fast',
      'all': [
        {
          'name': 'Fast',
          'proto': 'Trojan',
          'delay': resolvedDelay,
          'testing': testing,
        },
      ],
    },
  ],
};

Finder _key(String value) => find.byKey(ValueKey(value));

Finder _in(String key, String text) =>
    find.descendant(of: _key(key), matching: find.text(text));

SkyIcon _star(WidgetTester tester, String name) => tester.widget<SkyIcon>(
  find.descendant(
    of: _key('sky-proxy-fav-$name'),
    matching: find.byWidgetPredicate(
      (widget) => widget is SkyIcon && widget.icon == SkyIcons.star,
    ),
  ),
);

void _size(WidgetTester tester, Size size) {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
}

Future<void> _pumpPage(
  WidgetTester tester,
  Map<String, Object?> data,
  SkyProxiesDispatch onDispatch,
) => tester.pumpWidget(
  WidgetsApp(
    color: const Color(0xffffffff),
    builder: (_, _) => SkyTheme(
      data: const SkyThemeData(),
      child: SingleChildScrollView(
        child: SkyProxiesPage(
          snapshot: SkySnapshotData.fromMap(data),
          onDispatch: onDispatch,
        ),
      ),
    ),
  ),
);

void main() {
  late List<List<Object>> calls;
  void dispatch(String action, Map<String, Object?> args) =>
      calls.add([action, args]);

  setUp(() => calls = []);

  test('formats delays and uses inclusive latency tone boundaries', () {
    for (final delay in [null, -2, 0]) {
      expect(latencyTone(delay), SkyLatencyTone.none);
      expect(fmtLatency(delay), '超时');
    }
    expect(latencyTone(1), SkyLatencyTone.good);
    expect(latencyTone(120), SkyLatencyTone.good);
    expect(latencyTone(120.5), SkyLatencyTone.warn);
    expect(latencyTone(250), SkyLatencyTone.warn);
    expect(latencyTone(251), SkyLatencyTone.bad);
    expect(fmtLatency(42.6), '43 ms');
  });

  test(
    'hidden subgroup resolves the leaf without becoming a visible group',
    () {
      final data = SkySnapshotData.fromMap({
        'running': true,
        'groupName': 'Main',
        'groups': [
          {
            'name': 'Main',
            'now': 'Hidden',
            'all': [
              {'name': 'Hidden', 'isGroup': true},
            ],
          },
        ],
        'hiddenGroups': [
          {
            'name': 'Hidden',
            'now': 'Leaf',
            'all': [
              {'name': 'Leaf', 'delay': 42},
            ],
          },
        ],
      });
      expect(data.groups.map((group) => group.name), ['Main']);
      expect(currentExit(data).name, '待探测');
      final child = data.groups.single.all.single;
      expect(resolveMeasuredNode(data, child).name, 'Leaf');
      expect(lowestDelayNode(data, data.groups.single), same(child));
      expect(lowestDelayNode(data, data.groups.single)?.name, 'Hidden');
    },
  );

  testWidgets('best selection sends the visible group direct hidden child', (tester) async {
    await _pumpPage(tester, {
      'running': true,
      'groupName': 'Main',
      'groups': [
        {'name': 'Main', 'type': 'Selector', 'now': 'Hidden', 'all': [
          {'name': 'Hidden', 'isGroup': true},
        ]},
      ],
      'hiddenGroups': [
        {'name': 'Hidden', 'now': 'Leaf', 'all': [
          {'name': 'Leaf', 'delay': 42},
        ]},
      ],
    }, dispatch);
    await tester.tap(_key(_bestKey));
    expect(calls, [
      ['selectNode', {'group': 'Main', 'node': 'Hidden'}],
    ]);
    expect(_key('sky-proxy-group-Hidden'), findsNothing);
  });

  test('selects the active group and compares resolved leaf delays', () {
    final data = SkySnapshotData.fromMap(_snapshot(group: 'Auto'));
    expect(activeProxyGroup(data)?.name, 'Auto');
    expect(activeProxyGroup(SkySnapshotData.empty), isNull);
    final fallback = SkySnapshotData.fromMap(_snapshot(group: 'missing'));
    expect(activeProxyGroup(fallback), same(fallback.groups.first));

    final proxy = data.groups.first;
    final auto = proxy.all.first;
    final west = proxy.all[1];
    expect(west.mult, '2×');
    expect(resolveMeasuredNode(data, west), same(west));
    expect(resolveMeasuredNode(data, auto), same(data.groups.last.all.single));
    expect(lowestDelayNode(data, proxy), same(auto));

    final noMeasurement = SkySnapshotData.fromMap(
      _snapshot(resolvedDelay: null, directDelay: -1),
    );
    expect(lowestDelayNode(noMeasurement, noMeasurement.groups.first), isNull);
  });

  test(
    'resolves deep selections to a leaf but not cycles or missing groups',
    () {
      SkySnapshotData chain(String end) {
        const depth = 8;
        return SkySnapshotData.fromMap({
          'groups': [
            {
              'name': 'Proxy',
              'all': [
                {'name': 'Group 0', 'isGroup': true},
              ],
            },
            for (var index = 0; index < depth; index++)
              {
                'name': 'Group $index',
                'now': index + 1 < depth ? 'Group ${index + 1}' : end,
                'all': [
                  if (index + 1 < depth)
                    {'name': 'Group ${index + 1}', 'isGroup': true}
                  else if (end == 'Leaf')
                    {'name': 'Leaf', 'delay': 20}
                  else
                    {'name': end, 'isGroup': true},
                ],
              },
          ],
        });
      }

      final deep = chain('Leaf');
      expect(
        resolveMeasuredNode(deep, deep.groups.first.all.single),
        same(deep.groups.last.all.single),
      );
      for (final end in ['Group 0', 'Missing']) {
        final data = chain(end);
        final resolved = resolveMeasuredNode(data, data.groups.first.all.single);
        expect(
          resolved.name,
          '无法解析',
          reason: 'No leaf is reachable through $end',
        );
        expect(resolved.delay, isNull);
      }
    },
  );

  testWidgets(
    'exit IP toggles visibility and handles stopped and failed probes',
    (tester) async {
      final ip = _key('sky-proxies-exit-ip');
      await _pumpPage(tester, _snapshot(), dispatch);
      expect(find.text('规则'), findsOneWidget);
      expect(find.text(_ip), findsOneWidget);
      await tester.tap(ip);
      expect(calls.removeLast(), [
        'settings',
        {'key': 'hideIp', 'value': true},
      ]);

      await _pumpPage(tester, _snapshot(hideIp: true), dispatch);
      expect(find.text('•••••'), findsOneWidget);
      expect(find.text(_ip), findsNothing);
      await tester.tap(ip);
      expect(calls.removeLast(), [
        'settings',
        {'key': 'hideIp', 'value': false},
      ]);

      for (final data in [
        _snapshot(running: false),
        _snapshot(safeMode: true),
      ]) {
        await _pumpPage(tester, data, dispatch);
        expect(find.text('—'), findsOneWidget);
        expect(ip, findsNothing);
      }

      await _pumpPage(tester, _snapshot(ip: null, phase: 'probing'), dispatch);
      expect(find.text('查询中…'), findsOneWidget);
      await _pumpPage(tester, _snapshot(ip: '', phase: 'failed'), dispatch);
      expect(find.text('查询失败'), findsOneWidget);
      expect(find.text('重试'), findsOneWidget);
      await tester.tap(_key('sky-proxies-refresh-exit'));
      expect(calls, [
        ['refreshExit', <String, Object?>{}],
      ]);
    },
  );

  testWidgets(
    'groups dispatch switching and URLTest handles its own selection',
    (tester) async {
      await _pumpPage(tester, _snapshot(), dispatch);
      await tester.tap(_key('sky-proxy-group-Auto'));
      expect(calls, [
        [
          'selectGroup',
          {'group': 'Auto'},
        ],
      ]);

      calls.clear();
      await _pumpPage(tester, _snapshot(group: 'Auto'), dispatch);
      expect(find.text('URLTest · 自动优选'), findsOneWidget);
      expect(_key(_bestKey), findsNothing);
      expect(find.text('Nested（已选中）'), findsOneWidget);
      await tester.tap(find.text('Nested（已选中）'));
      expect(calls, isEmpty);
    },
  );

  testWidgets(
    'selector dispatches node and best selection separately from stars',
    (tester) async {
      await _pumpPage(tester, _snapshot(), dispatch);
      expect(_in('sky-proxy-node-West', '2×'), findsOneWidget);
      expect(_in('sky-proxy-node-Auto', '39 ms'), findsOneWidget);
      expect(_in('sky-proxy-node-Offline', '超时'), findsOneWidget);
      expect(_star(tester, 'West').filled, isTrue);
      expect(_star(tester, 'Offline').filled, isFalse);

      await tester.tap(_key('sky-proxy-node-Offline'));
      await tester.tap(_key(_bestKey));
      expect(calls, [
        [
          'selectNode',
          {'group': 'Proxy', 'node': 'Offline'},
        ],
        [
          'selectNode',
          {'group': 'Proxy', 'node': 'Auto'},
        ],
      ]);

      calls.clear();
      await tester.tap(_key('sky-proxy-fav-West'));
      expect(calls, [
        [
          'favoriteNode',
          {'group': 'Proxy', 'node': 'West'},
        ],
      ]);
    },
  );

  testWidgets('testing a resolved node disables both group actions', (
    tester,
  ) async {
    await _pumpPage(tester, _snapshot(), dispatch);
    await tester.tap(_key(_testKey));
    expect(calls, [
      [
        'testGroup',
        {'group': 'Proxy'},
      ],
    ]);

    calls.clear();
    await _pumpPage(tester, _snapshot(testing: true), dispatch);
    expect(_in(_testKey, '测速中'), findsOneWidget);
    expect(_in('sky-proxy-node-Auto', '测速中'), findsOneWidget);
    for (final key in [_testKey, _bestKey]) {
      expect(tester.widget<SkyButton>(_key(key)).onPressed, isNull);
      await tester.tap(_key(key), warnIfMissed: false);
    }
    expect(calls, isEmpty);

    await _pumpPage(
      tester,
      _snapshot(resolvedDelay: null, directDelay: 0),
      dispatch,
    );
    expect(tester.widget<SkyButton>(_key(_bestKey)).onPressed, isNull);
    expect(tester.widget<SkyButton>(_key(_testKey)).onPressed, isNotNull);
  });

  testWidgets('empty groups and single-column nodes fit a 480 dp viewport', (
    tester,
  ) async {
    _size(tester, const Size(480, 800));
    await _pumpPage(tester, const {}, dispatch);
    expect(find.text('暂无策略组'), findsOneWidget);
    expect(find.text('请先导入并启用配置文件'), findsOneWidget);
    expect(_key(_testKey), findsNothing);

    await _pumpPage(tester, _snapshot(), dispatch);
    final auto = tester.getRect(_key('sky-proxy-node-Auto'));
    final west = tester.getRect(_key('sky-proxy-node-West'));
    expect(auto.left, west.left);
    expect(west.top - auto.bottom, closeTo(12, 0.01));
    expect(tester.takeException(), isNull);
  });

  testWidgets('exit control stays pinned and tappable while nodes scroll', (
    tester,
  ) async {
    _size(tester, const Size(480, 320));
    await _pumpPage(tester, _snapshot(), dispatch);
    final ip = _key('sky-proxies-exit-ip');
    final initial = tester.getTopLeft(ip);
    final node = _key('sky-proxy-node-West');
    final nodeTop = tester.getTopLeft(node).dy;
    final position = tester
        .state<ScrollableState>(find.byType(Scrollable))
        .position;
    expect(position.maxScrollExtent, greaterThan(24));
    position.jumpTo(24);
    await tester.pump();
    expect(tester.getTopLeft(ip), initial);
    expect(tester.getTopLeft(node).dy, closeTo(nodeTop - 24, 0.01));
    await tester.tap(ip);
    expect(calls, [
      [
        'settings',
        {'key': 'hideIp', 'value': true},
      ],
    ]);
  });

  group('native shell', () {
    setUp(() {
      final previousStore = SharedPreferencesStorePlatform.instance;
      SharedPreferencesStorePlatform.instance =
          InMemorySharedPreferencesStore.empty();
      addTearDown(
        () => SharedPreferencesStorePlatform.instance = previousStore,
      );
    });

    testWidgets('switches to the snapshot-backed proxies destination', (
      tester,
    ) async {
      _size(tester, const Size(1280, 960));
      await tester.pumpWidget(
        WidgetsApp(
          color: const Color(0xffffffff),
          builder: (_, _) => ProviderScope(
            child: SkyNativeView(
              snapshotOverride: () => _snapshot(),
              onDispatchOverride: (action, args) {
                dispatch(action, args);
                return true;
              },
            ),
          ),
        ),
      );
      await tester.tap(_key('sky-nav-proxies'));
      await tester.pumpAndSettle();
      expect(find.byType(SkyProxiesPage), findsOneWidget);
      expect(_key('sky-current-destination'), findsNothing);
      await tester.tap(_key('sky-proxy-group-Auto'));
      expect(calls, [
        [
          'selectGroup',
          {'group': 'Auto'},
        ],
      ]);
    });

    testWidgets(
      'preview updates favorites, selection, IP and measured latency',
      (tester) async {
        _size(tester, const Size(1280, 960));
        await tester.pumpWidget(const ProviderScope(child: SkyPreviewApp()));
        await tester.tap(_key('sky-nav-proxies'));
        await tester.pumpAndSettle();

        final west = _key('sky-proxy-node-US-West 03');
        await tester.tap(west);
        await tester.pump();
        expect(_in('sky-proxy-group-Proxy', 'US-West 03'), findsOneWidget);

        await tester.tap(_key('sky-proxy-fav-US-West 03'));
        await tester.pump();
        expect(_star(tester, 'US-West 03').filled, isTrue);
        await tester.tap(_key('sky-proxies-exit-ip'));
        await tester.pump();
        expect(find.text('•••••'), findsOneWidget);

        await tester.tap(_key(_testKey));
        await tester.pump();
        expect(_in(_testKey, '测速中'), findsOneWidget);
        await tester.pump(const Duration(milliseconds: 450));
        expect(_in(_testKey, '组内测速'), findsOneWidget);
        expect(_in('sky-proxy-node-US-West 03', '超时'), findsOneWidget);

        await tester.tap(_key('sky-proxy-group-Auto'));
        await tester.pump();
        expect(find.text('URLTest · 自动优选'), findsOneWidget);
        expect(_key(_bestKey), findsNothing);
      },
    );
  });
}
