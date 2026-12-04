import 'dart:async';

import 'package:fl_clash/core/controller.dart';
import 'package:fl_clash/core/interface.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/sky_preview_main.dart';
import 'package:fl_clash/state.dart';
import 'package:fl_clash/views/sky_ui/flutter/models/sky_snapshot.dart';
import 'package:fl_clash/views/sky_ui/flutter/pages/sky_activity_page.dart';
import 'package:fl_clash/views/sky_ui/flutter/sky_native_view.dart';
import 'package:fl_clash/views/sky_ui/flutter/sky_shell.dart';
import 'package:fl_clash/views/sky_ui/flutter/tokens/sky_theme.dart';
import 'package:fl_clash/views/sky_ui/flutter/widgets/sky_button.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

class _SamplingCore extends Mock implements CoreHandlerInterface {
  int samples = 0;

  @override
  Future<R> getConnectionsWith<R>(R Function(List<TrackerInfo>) present) async {
    samples++;
    return present(const []);
  }
}

const _connections = <Map<String, Object?>>[
  {
    'id': 'proxy',
    'host': 'proxy.example',
    'app': 'Browser',
    'net': 'TCP',
    'rule': 'DOMAIN',
    'chain': 'Proxy → Tokyo',
    'node': 'Tokyo',
    'kind': 'proxy',
    'down': 2048,
    'up': 1024,
    'downRate': 128,
    'upRate': 64,
    'age': '2m',
    'src': '127.0.0.1:1234',
  },
  {
    'id': 'direct',
    'host': 'direct.example',
    'app': 'Terminal',
    'net': 'UDP',
    'rule': 'GEOIP',
    'chain': 'DIRECT',
    'node': 'DIRECT',
    'kind': 'direct',
    'down': 42,
    'up': 50,
    'age': '3m',
    'src': '192.0.2.1',
  },
  {
    'id': 'wg',
    'host': 'tunnel.example',
    'app': 'Tunnel',
    'net': 'UDP',
    'rule': 'MATCH',
    'chain': 'WireGuard',
    'node': 'Home',
    'kind': 'wg',
    'age': '4m',
  },
  {
    'id': 'reject',
    'host': 'blocked.example',
    'app': 'Browser',
    'net': 'TCP',
    'rule': 'REJECT',
    'chain': 'REJECT',
    'node': 'REJECT',
    'kind': 'reject',
    'age': '1m',
  },
];

Map<String, Object?> _data({
  List<Map<String, Object?>> conns = _connections,
  List<Map<String, Object?>> logs = const [
    {'time': '12:00:00', 'lv': 'info', 'msg': 'connected to proxy'},
    {'time': '12:00:01', 'lv': 'error', 'msg': 'lookup failed'},
    {'time': '12:00:02', 'lv': 'debug', 'msg': 'resolver cache hit'},
  ],
  List<String> actions = const ['closeConn', 'closeAll'],
  bool openLogs = true,
}) => {
  'actions': actions,
  'openLogs': openLogs,
  'conns': conns,
  'history': const [
    {
      'id': 'old',
      'host': 'old.example',
      'app': 'Browser',
      'net': 'TCP',
      'rule': 'MATCH',
      'chain': 'DIRECT',
      'node': 'DIRECT',
      'kind': 'direct',
      'down': 5000,
      'up': 800,
      'age': '12:15',
    },
  ],
  'dnsList': const [
    {
      'time': '12:00:03',
      'domain': 'dns.example',
      'qtype': 'AAAA',
      'answer': '2001:db8::1',
      'server': '1.1.1.1',
      'ms': 25,
    },
  ],
  'logs': logs,
};

Finder _key(String value) => find.byKey(ValueKey(value));
Finder _field(String key) =>
    find.descendant(of: _key(key), matching: find.byType(EditableText));

void _size(WidgetTester tester, [Size size = const Size(1280, 940)]) {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
}

Widget _app(
  Map<String, Object?> data,
  FutureOr<Object?> Function(String, Map<String, Object?>) dispatch, {
  ValueChanged<String>? onTabChanged,
  ValueChanged<bool>? onLogVisibility,
}) => WidgetsApp(
  color: const Color(0xffffffff),
  builder: (_, _) => SkyTheme(
    data: const SkyThemeData(),
    child: Overlay.wrap(
      child: SingleChildScrollView(
        child: SkyActivityPage(
          snapshot: SkySnapshotData.fromMap(data),
          onDispatch: dispatch,
          onTabChanged: onTabChanged,
          onLogVisibility: onLogVisibility,
        ),
      ),
    ),
  ),
);

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<void> _text(WidgetTester tester, String text) =>
    _tap(tester, find.text(text).first);

void main() {
  late List<(String, Map<String, Object?>)> calls;
  setUp(() {
    calls = [];
    final previous = SharedPreferencesStorePlatform.instance;
    SharedPreferencesStorePlatform.instance =
        InMemorySharedPreferencesStore.empty();
    addTearDown(() => SharedPreferencesStorePlatform.instance = previous);
  });

  Object dispatch(String action, Map<String, Object?> args) {
    calls.add((action, args));
    return true;
  }

  test('snapshot parses activity data and protects collections', () {
    final snapshot = SkySnapshotData.fromMap(_data());
    expect(snapshot.conns.first.host, 'proxy.example');
    expect(snapshot.conns.first.downRate, 128);
    expect(snapshot.history.single.id, 'old');
    expect(snapshot.dnsList.single.qtype, 'AAAA');
    expect(snapshot.logs[1].level, 'error');
    expect(() => snapshot.conns.clear(), throwsUnsupportedError);
    expect(() => snapshot.history.clear(), throwsUnsupportedError);
    expect(() => snapshot.dnsList.clear(), throwsUnsupportedError);
    expect(() => snapshot.logs.clear(), throwsUnsupportedError);
    final empty = SkySnapshotData.fromMap({});
    expect(empty.conns, isEmpty);
    expect(empty.history, isEmpty);
    expect(empty.dnsList, isEmpty);
    expect(empty.logs, isEmpty);
  });

  testWidgets('tabs, search and route filters display matching records', (
    tester,
  ) async {
    _size(tester);
    await tester.pumpWidget(_app(_data(), dispatch));
    expect(find.text('proxy.example'), findsOneWidget);
    for (final (label, host) in [
      ('代理', 'proxy.example'),
      ('直连', 'direct.example'),
      ('隧道', 'tunnel.example'),
      ('拦截', 'blocked.example'),
    ]) {
      await _text(tester, label);
      expect(find.text(host), findsOneWidget);
      expect(find.text('共 1 条'), findsOneWidget);
    }
    await _text(tester, '全部');
    await tester.enterText(_field('sky-activity-search'), '192.0.2.1');
    await tester.pump();
    expect(find.text('direct.example'), findsOneWidget);
    expect(find.text('proxy.example'), findsNothing);
    await tester.enterText(_field('sky-activity-search'), '');
    await _text(tester, '连接历史');
    expect(find.text('old.example'), findsOneWidget);
    await _text(tester, 'DNS 查询');
    expect(find.text('dns.example'), findsOneWidget);
    await tester.enterText(_field('sky-activity-search'), '2001:db8');
    await tester.pump();
    expect(find.text('dns.example'), findsOneWidget);
    await tester.enterText(_field('sky-activity-search'), 'missing');
    await tester.pump();
    expect(find.text('dns.example'), findsNothing);
    await _text(tester, '实时连接');
  });

  testWidgets('reports the selected tab and logs drawer visibility', (
    tester,
  ) async {
    _size(tester);
    final tabs = <String>[];
    final logs = <bool>[];
    await tester.pumpWidget(
      _app(
        _data(),
        dispatch,
        onTabChanged: tabs.add,
        onLogVisibility: logs.add,
      ),
    );
    await _text(tester, '连接历史');
    await _text(tester, 'DNS 查询');
    expect(tabs, ['history', 'dns']);
    await _text(tester, '内核日志');
    expect(logs, [true]);
    await _tap(tester, find.bySemanticsLabel('关闭日志'));
    expect(logs, [true, false]);
  });

  testWidgets('DNS updates from its provider without sampling connections', (
    tester,
  ) async {
    _size(tester);
    PackageInfo previous;
    try {
      previous = globalState.packageInfo;
    } catch (_) {
      previous = PackageInfo(
        appName: '',
        packageName: '',
        version: '',
        buildNumber: '',
      );
    }
    addTearDown(() => globalState.packageInfo = previous);
    globalState.packageInfo = PackageInfo(
      appName: 'test',
      packageName: 'test',
      version: '1',
      buildNumber: '1',
    );
    final core = _SamplingCore();
    final container = ProviderContainer(
      overrides: [
        coreHandlerProvider.overrideWithValue(CoreController.scoped(core)),
      ],
    );
    addTearDown(container.dispose);
    container.read(coreStatusProvider.notifier).value = CoreStatus.connected;
    await tester.pumpWidget(
      WidgetsApp(
        color: const Color(0xffffffff),
        builder: (_, _) => UncontrolledProviderScope(
          container: container,
          child: const SkyNativeView(
            initialDestination: SkyDestination.activity,
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    expect(core.samples, greaterThan(0));
    await _text(tester, 'DNS 查询');
    final before = core.samples;
    await tester.pump(const Duration(seconds: 3));
    expect(core.samples, before);
    container
        .read(dnsQueriesProvider.notifier)
        .addQuery(
          DnsQuery(
            domain: 'live-dns.example',
            type: 'A',
            time: DateTime.utc(2026),
          ),
        );
    await tester.pump();
    await tester.pump();
    expect(find.text('live-dns.example'), findsOneWidget);
    await _text(tester, '内核日志');
    await tester.pump(const Duration(seconds: 2));
    expect(core.samples, before);
    await _tap(tester, find.bySemanticsLabel('关闭日志'));
    await _text(tester, '实时连接');
    await tester.pump();
    expect(core.samples, greaterThan(before));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('pause freezes only live connections until resumed', (tester) async {
    _size(tester);
    await tester.pumpWidget(_app(_data(), dispatch));
    await _text(tester, '暂停刷新');
    final updated = _data(conns: [
      {..._connections.first, 'host': 'new-live.example'},
    ]);
    updated['history'] = [
      {..._connections.first, 'host': 'new-history.example'},
    ];
    updated['dnsList'] = const [
      {'domain': 'new-dns.example', 'qtype': 'A', 'answer': '192.0.2.2'},
    ];
    await tester.pumpWidget(_app(updated, dispatch));
    await tester.pump();
    expect(find.text('proxy.example'), findsOneWidget);
    expect(find.text('new-live.example'), findsNothing);
    await _text(tester, '连接历史');
    expect(find.text('new-history.example'), findsOneWidget);
    expect(find.text('old.example'), findsNothing);
    await _text(tester, 'DNS 查询');
    expect(find.text('new-dns.example'), findsOneWidget);
    expect(find.text('dns.example'), findsNothing);
    await _text(tester, '实时连接');
    expect(find.text('proxy.example'), findsOneWidget);
    await _text(tester, '继续刷新');
    expect(find.text('new-live.example'), findsOneWidget);
    expect(find.text('proxy.example'), findsNothing);
  });

  testWidgets('paused stale connections cannot be disconnected', (
    tester,
  ) async {
    _size(tester);
    await tester.pumpWidget(_app(_data(), dispatch));
    await _text(tester, '暂停刷新');
    await tester.pumpWidget(_app(_data(conns: const []), dispatch));
    await tester.pump();
    expect(find.text('proxy.example'), findsOneWidget);
    expect(
      tester.widget<SkyIconButton>(_key('sky-disconnect-proxy')).onPressed,
      isNull,
    );
    await _tap(tester, _key('sky-connection-proxy'));
    final disconnect = find.text('断开连接');
    if (disconnect.evaluate().isNotEmpty) {
      expect(
        tester
            .widget<SkyButton>(
              find
                  .ancestor(of: disconnect, matching: find.byType(SkyButton))
                  .first,
            )
            .onPressed,
        isNull,
      );
    }
    expect(calls, isEmpty);
  });

  testWidgets('disabled log recording still shows retained log lines', (
    tester,
  ) async {
    _size(tester);
    await tester.pumpWidget(_app(_data(openLogs: false), dispatch));
    await _text(tester, '内核日志');
    expect(find.textContaining('日志记录未开启'), findsOneWidget);
    expect(find.textContaining('lookup failed'), findsOneWidget);
  });

  testWidgets(
    'connection details are selectable and actions dispatch with confirmation',
    (tester) async {
      _size(tester);
      await tester.pumpWidget(_app(_data(), dispatch));
      await _tap(tester, _key('sky-connection-proxy'));
      expect(find.text('连接详情'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(SelectableRegion),
          matching: find.text('127.0.0.1:1234'),
        ),
        findsOneWidget,
      );
      await _text(tester, '断开连接');
      expect(calls.single.$1, 'closeConn');
      expect(calls.single.$2, {'id': 'proxy'});
      await _text(tester, '断开全部');
      expect(find.text('断开全部连接'), findsOneWidget);
      expect(calls, hasLength(1));
      await _text(tester, '取消');
      expect(calls, hasLength(1));
      await _text(tester, '断开全部');
      await _tap(tester, find.text('断开全部').last);
      expect(calls.last.$1, 'closeAll');
      expect(calls.last.$2, isEmpty);
    },
  );

  testWidgets('disabled actions and pending disconnect cannot dispatch again', (
    tester,
  ) async {
    _size(tester);
    final pending = Completer<Object?>();
    var count = 0;
    await tester.pumpWidget(
      _app(_data(), (action, args) {
        count++;
        return pending.future;
      }),
    );
    await _tap(tester, _key('sky-disconnect-proxy'));
    expect(
      tester.widget<SkyIconButton>(_key('sky-disconnect-proxy')).onPressed,
      isNull,
    );
    expect(count, 1);
    pending.completeError(StateError('closed by core'));
    await tester.pumpAndSettle();
    expect(find.text('操作失败，请重试。'), findsOneWidget);
    expect(
      tester.widget<SkyIconButton>(_key('sky-disconnect-proxy')).onPressed,
      isNotNull,
    );
    await tester.pumpWidget(_app(_data(actions: const []), dispatch));
    expect(
      tester.widget<SkyIconButton>(_key('sky-disconnect-proxy')).onPressed,
      isNull,
    );
  });

  testWidgets('DNS detail exposes selectable answers at narrow width', (
    tester,
  ) async {
    _size(tester, const Size(400, 720));
    await tester.pumpWidget(_app(_data(), dispatch));
    await _text(tester, 'DNS 查询');
    await _tap(tester, _key('sky-dns-0'));
    expect(find.text('DNS 查询详情'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(SelectableRegion),
        matching: find.text('2001:db8::1'),
      ),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('logs drawer filters and updates without closing', (
    tester,
  ) async {
    _size(tester);
    await tester.pumpWidget(_app(_data(), dispatch));
    await _text(tester, '内核日志');
    expect(find.textContaining('lookup failed'), findsOneWidget);
    await _tap(tester, _key('sky-logs-level-error'));
    expect(find.textContaining('lookup failed'), findsOneWidget);
    expect(find.textContaining('connected to proxy'), findsNothing);
    await tester.enterText(_field('sky-logs-search'), 'new failure');
    await tester.pump();
    expect(find.textContaining('lookup failed'), findsNothing);
    await tester.pumpWidget(
      _app(
        _data(
          logs: const [
            {'time': '12:01:00', 'lv': 'error', 'msg': 'new failure'},
          ],
        ),
        dispatch,
      ),
    );
    await tester.pump();
    expect(
      find.descendant(
        of: find.byType(SelectableRegion),
        matching: find.textContaining('new failure'),
      ),
      findsOneWidget,
    );
    expect(find.text('内核日志'), findsWidgets);
    await _tap(tester, find.text('暂停刷新').last);
    await tester.pumpWidget(
      _app(
        _data(
          logs: const [
            {'time': '12:01:01', 'lv': 'error', 'msg': 'new failure again'},
          ],
        ),
        dispatch,
      ),
    );
    await tester.pump();
    expect(find.textContaining('new failure again'), findsNothing);
    await _tap(tester, find.text('继续刷新').last);
    expect(find.textContaining('new failure again'), findsOneWidget);
  });

  testWidgets('preview opens activity, closes a connection and shows logs', (
    tester,
  ) async {
    _size(tester);
    await tester.pumpWidget(const ProviderScope(child: SkyPreviewApp()));
    await _tap(tester, _key('sky-nav-activity'));
    expect(find.text('api.github.com'), findsOneWidget);
    await _tap(tester, _key('sky-disconnect-conn-1'));
    expect(find.text('api.github.com'), findsNothing);
    await _text(tester, '连接历史');
    expect(find.text('api.github.com'), findsOneWidget);
    await _text(tester, '实时连接');
    await _text(tester, '断开全部');
    await _tap(tester, find.text('断开全部').last);
    expect(find.text('共 0 条'), findsOneWidget);
    await _text(tester, '连接历史');
    expect(find.text('共 6 条'), findsOneWidget);
    await _text(tester, '内核日志');
    expect(find.byKey(const ValueKey('sky-logs-search')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    expect(tester.takeException(), isNull);
  });
}
