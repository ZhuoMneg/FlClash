import 'dart:async';

import 'package:fl_clash/sky_preview_main.dart';
import 'package:fl_clash/views/sky_ui/flutter/models/sky_snapshot.dart';
import 'package:fl_clash/views/sky_ui/flutter/pages/sky_routing_page.dart';
import 'package:fl_clash/views/sky_ui/flutter/sky_native_view.dart';
import 'package:fl_clash/views/sky_ui/flutter/tokens/sky_theme.dart';
import 'package:fl_clash/views/sky_ui/flutter/widgets/sky_button.dart';
import 'package:fl_clash/views/sky_ui/flutter/widgets/sky_input.dart';
import 'package:fl_clash/views/sky_ui/flutter/widgets/sky_switch.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

const _actions = ['ruleAdd', 'ruleToggle', 'ruleMove', 'ruleDelete'];
const _longPayload =
    'this.rule.keeps.the.complete.matching.content.available.for.copying.example.net';

const _rules = <Map<String, Object?>>[
  {
    'id': 'exact',
    'scope': 'profile',
    'profileId': 'one',
    'type': 'DOMAIN',
    'payload': 'example.org',
    'target': 'Proxy',
  },
  {
    'id': 'suffix',
    'scope': 'profile',
    'profileId': 'one',
    'type': 'DOMAIN-SUFFIX',
    'payload': 'example.net',
    'target': '__HOME_ROUTER_WG__',
  },
  {
    'id': 'imported',
    'scope': 'profile',
    'profileId': 'one',
    'type': 'DOMAIN',
    'payload': _longPayload,
    'target': 'Auto',
    'locked': true,
  },
  {
    'id': 'other',
    'scope': 'profile',
    'profileId': 'two',
    'type': 'DOMAIN',
    'payload': 'other.org',
    'target': 'REJECT',
  },
  {
    'id': 'disabled',
    'scope': 'profile',
    'profileId': 'one',
    'type': 'DOMAIN',
    'payload': 'blocked.org',
    'target': 'REJECT',
    'enabled': false,
  },
  {
    'id': 'catchall',
    'scope': 'profile',
    'profileId': 'one',
    'type': 'MATCH',
    'target': 'Proxy',
    'locked': true,
  },
  {
    'id': 'global-exact',
    'scope': 'global',
    'type': 'DOMAIN',
    'payload': 'example.org',
    'target': 'REJECT',
    'canToggle': true,
  },
  {
    'id': 'keyword',
    'scope': 'global',
    'type': 'DOMAIN-KEYWORD',
    'payload': 'telemetry',
    'target': 'REJECT',
    'canToggle': true,
  },
  {
    'id': 'cidr',
    'scope': 'global',
    'type': 'IP-CIDR',
    'payload': '203.0.113.0/24',
    'target': 'DIRECT',
  },
  {
    'id': 'host-cidr',
    'scope': 'global',
    'type': 'IP-CIDR',
    'payload': '198.51.100.7/32',
    'target': 'REJECT-DROP',
  },
  {
    'id': 'ipv6',
    'scope': 'global',
    'type': 'IP-CIDR6',
    'payload': '2001:db8::/32',
    'target': 'DIRECT',
  },
  {
    'id': 'lan',
    'scope': 'global',
    'type': 'GEOIP',
    'payload': 'LAN',
    'target': 'DIRECT',
  },
  {
    'id': 'streaming',
    'scope': 'sets',
    'type': 'RULE-SET',
    'payload': 'streaming',
    'locked': true,
    'count': 174,
  },
];

Map<String, Object?> _snapshot({
  String? activeId = 'one',
  List<String> actions = _actions,
  List<String> targets = const ['Proxy', 'Auto', 'DIRECT', 'REJECT'],
  List<Map<String, Object?>> rules = _rules,
}) => {
  'actions': actions,
  'profiles': const [
    {'id': 'one', 'name': 'Main'},
    {'id': 'two', 'name': 'Backup'},
  ],
  'activeProfileId': activeId,
  'profileRuleTargets': targets,
  'rules': rules,
  'groups': const [
    {'name': 'Proxy', 'now': 'Auto'},
    {'name': 'Auto', 'now': 'HK-01'},
    {'name': 'Loop A', 'now': 'Loop B'},
    {'name': 'Loop B', 'now': 'Loop A'},
  ],
};

Finder _key(String name) => find.byKey(ValueKey(name));

Finder _row(String id, {String scope = 'profile'}) =>
    _key('sky-rule-$scope-$id');

Finder _field(String key) =>
    find.descendant(of: _key(key), matching: find.byType(EditableText));

Finder _menuOption(String label) => find
    .descendant(
      of: find.byType(CompositedTransformFollower),
      matching: find.text(label),
    )
    .hitTestable();

SkyButton _button(WidgetTester tester, String label) =>
    tester.widget<SkyButton>(
      find
          .ancestor(of: find.text(label), matching: find.byType(SkyButton))
          .first,
    );

SkyIconButton _icon(WidgetTester tester, String label, String id) =>
    tester.widget<SkyIconButton>(_key('sky-rule-$label-$id'));

SkySwitch _switch(WidgetTester tester, String id, {String scope = 'global'}) =>
    tester.widget<SkySwitch>(
      find.descendant(
        of: _row(id, scope: scope),
        matching: find.byType(SkySwitch),
      ),
    );

void _size(WidgetTester tester, [Size size = const Size(1280, 940)]) {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
}

Future<void> _pumpPage(
  WidgetTester tester, {
  required SkyRoutingDispatch dispatch,
  Map<String, Object?>? data,
  Size size = const Size(1280, 940),
  bool compact = false,
}) async {
  _size(tester, size);
  await tester.pumpWidget(
    WidgetsApp(
      color: const Color(0xffffffff),
      builder: (_, _) => SkyTheme(
        data: SkyThemeData(compact: compact),
        child: Overlay.wrap(
          child: SingleChildScrollView(
            child: SkyRoutingPage(
              snapshot: SkySnapshotData.fromMap(data ?? _snapshot()),
              onDispatch: dispatch,
            ),
          ),
        ),
      ),
    ),
  );
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<void> _tapText(WidgetTester tester, String label) =>
    _tap(tester, find.text(label).first);

Future<void> _openRouting(WidgetTester tester, String profileId) async {
  await _tap(tester, _key('sky-nav-profiles'));
  await tester.tap(
    _key(profileId),
    buttons: kSecondaryMouseButton,
    kind: PointerDeviceKind.mouse,
  );
  await tester.pumpAndSettle();
  await _tapText(tester, '扩展');
}

void _expectDispatch(
  (String, Map<String, Object?>) call,
  String action,
  Map<String, Object?> args,
) {
  expect(call.$1, action);
  expect(call.$2, args);
}

List<Map<String, Object?>> get _suffixFirst => [
  _rules[1],
  _rules[0],
  ..._rules.skip(2),
];

Future<void> _testHost(
  WidgetTester tester,
  String host, {
  bool enter = false,
}) async {
  final field = find.byWidgetPredicate(
    (widget) => widget is SkyTextField && widget.label == '测试目的域名或 IP',
  );
  final editor = find.descendant(
    of: field,
    matching: find.byType(EditableText),
  );
  await tester.ensureVisible(editor);
  await tester.enterText(editor, host);
  if (enter) {
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
  } else {
    await _tapText(tester, '测试匹配');
  }
}

void main() {
  late List<(String, Map<String, Object?>)> calls;
  setUp(() {
    calls = [];
    final previousStore = SharedPreferencesStorePlatform.instance;
    SharedPreferencesStorePlatform.instance =
        InMemorySharedPreferencesStore.empty();
    addTearDown(() => SharedPreferencesStorePlatform.instance = previousStore);
  });

  Object dispatch(String action, Map<String, Object?> args) {
    calls.add((action, args));
    return true;
  }

  test(
    'snapshot reads rule fields, keeps defaults and exposes immutable lists',
    () {
      final snapshot = SkySnapshotData.fromMap(_snapshot());
      final rule = snapshot.rules.first;
      expect(rule.id, 'exact');
      expect(rule.scope, 'profile');
      expect(rule.profileId, 'one');
      expect(rule.type, 'DOMAIN');
      expect(rule.payload, 'example.org');
      expect(rule.target, 'Proxy');
      expect(rule.enabled, isTrue);
      expect(rule.canToggle, isFalse);
      expect(rule.locked, isFalse);
      expect(rule.count, isNull);
      expect(snapshot.rules.last.count, 174);
      expect(snapshot.rules.last.locked, isTrue);
      expect(snapshot.rules.last.profileId, isNull);
      expect(() => snapshot.rules.clear(), throwsUnsupportedError);
      expect(() => snapshot.profileRuleTargets.clear(), throwsUnsupportedError);
      expect(SkySnapshotData.fromMap({}).profileRuleTargets, [
        'DIRECT',
        'REJECT',
      ]);
      expect(SkySnapshotData.fromMap({}).rules, isEmpty);
    },
  );

  testWidgets('switching scopes shows their rules and available actions', (
    tester,
  ) async {
    await _pumpPage(tester, dispatch: dispatch);
    expect(
      tester.getTopLeft(find.text('规则命中测试器')).dx,
      greaterThan(tester.getTopRight(_key('sky-routing-search')).dx),
    );
    expect(_row('exact'), findsOneWidget);
    expect(_row('other'), findsNothing);
    expect(find.text('共 5 条'), findsOneWidget);
    await _tapText(tester, '全局规则');
    expect(_row('keyword', scope: 'global'), findsOneWidget);
    expect(find.text('共 6 条'), findsOneWidget);
    await _tapText(tester, '规则集');
    expect(find.text('streaming · 174 条'), findsOneWidget);
    expect(find.text('新增规则'), findsNothing);
    expect(_key('sky-rule-删除-streaming'), findsNothing);
    await _tapText(tester, 'streaming · 174 条');
    expect(find.text('规则集条数'), findsOneWidget);
    expect(find.text('174 条'), findsOneWidget);
    expect(find.text('删除'), findsNothing);
  });

  testWidgets('profile creation requires an active profile and the action', (
    tester,
  ) async {
    await _pumpPage(
      tester,
      dispatch: dispatch,
      data: _snapshot(activeId: null),
    );
    expect(find.text('共 0 条'), findsOneWidget);
    expect(_button(tester, '新增规则').onPressed, isNull);
    await _tapText(tester, '全局规则');
    expect(_button(tester, '新增规则').onPressed, isNotNull);
  });

  testWidgets(
    'search matches type, payload and target and preserves order numbers',
    (tester) async {
      await _pumpPage(tester, dispatch: dispatch);
      final search = _field('sky-routing-search');
      for (final (query, expected) in [
        ('domain-suffix', 1),
        ('EXAMPLE.ORG', 1),
        ('proxy', 2),
        ('no such rule', 0),
      ]) {
        await tester.enterText(search, query);
        await tester.pump();
        expect(find.text('共 $expected 条'), findsOneWidget);
        if (query == 'domain-suffix') {
          expect(
            find.descendant(of: _row('suffix'), matching: find.text('2')),
            findsOneWidget,
          );
          expect(_icon(tester, '上移', 'suffix').onPressed, isNotNull);
        }
      }
      expect(find.text('没有匹配的规则'), findsOneWidget);
      await _tap(tester, find.bySemanticsLabel('清除搜索'));
      expect(find.text('共 5 条'), findsOneWidget);
    },
  );

  testWidgets(
    'switch, moves and delete honor permissions and dispatch bridge arguments',
    (tester) async {
      await _pumpPage(tester, dispatch: dispatch);
      expect(_switch(tester, 'exact', scope: 'profile').onChanged, isNull);
      expect(_icon(tester, '上移', 'exact').onPressed, isNull);
      expect(_icon(tester, '下移', 'disabled').onPressed, isNull);
      for (final label in ['上移', '下移', '删除']) {
        expect(_icon(tester, label, 'imported').onPressed, isNull);
      }
      Future<void> confirm(List<Map<String, Object?>> rules) async {
        await _pumpPage(tester, dispatch: dispatch, data: _snapshot(rules: rules));
        await tester.pumpAndSettle();
      }

      await _tap(tester, _key('sky-rule-下移-exact'));
      await confirm(_suffixFirst);
      await _tap(tester, _key('sky-rule-上移-exact'));
      await confirm(_rules);
      await _tap(tester, _key('sky-rule-删除-suffix'));
      final remaining = _rules.where((rule) => rule['id'] != 'suffix').toList();
      await confirm(remaining);
      expect(_row('suffix'), findsNothing);
      await _tapText(tester, '全局规则');
      expect(_switch(tester, 'cidr').onChanged, isNull);
      await _tap(
        tester,
        find.descendant(
          of: _row('keyword', scope: 'global'),
          matching: find.byType(SkySwitch),
        ),
      );
      expect(calls.map((call) => call.$1), [
        'ruleMove', 'ruleMove', 'ruleDelete', 'ruleToggle',
      ]);
      for (var i = 0; i < 2; i++) {
        final args = calls[i].$2;
        expect(args['scope'], 'profile');
        expect(args['profileId'], 'one');
        expect(args['id'], 'exact');
        expect(args['direction'], i == 0 ? 1 : -1);
        expect(args['expectedOrder'], isNotEmpty);
        expect(args['expectedMovableOrder'], isNotEmpty);
      }
      final deletion = calls[2].$2;
      expect(deletion['scope'], 'profile');
      expect(deletion['profileId'], 'one');
      expect(deletion['id'], 'suffix');
      expect(deletion['expectedRule'], isNotNull);
      final toggle = calls[3].$2;
      expect(toggle['scope'], 'global');
      expect(toggle['profileId'], 'one');
      expect(toggle['id'], 'keyword');
      expect(toggle['enabled'], false);
      await confirm([
        for (final rule in remaining)
          if (rule['id'] == 'keyword') {...rule, 'enabled': false} else rule,
      ]);
      expect(_switch(tester, 'keyword').value, isFalse);
    },
  );

  testWidgets(
    'missing action capabilities disable otherwise available controls',
    (tester) async {
      await _pumpPage(
        tester,
        dispatch: dispatch,
        data: _snapshot(actions: []),
      );
      expect(_button(tester, '新增规则').onPressed, isNull);
      expect(_icon(tester, '下移', 'exact').onPressed, isNull);
      expect(_icon(tester, '删除', 'exact').onPressed, isNull);
      await _tapText(tester, '全局规则');
      expect(_switch(tester, 'keyword').onChanged, isNull);
      expect(calls, isEmpty);
    },
  );

  testWidgets(
    'compact detail keeps full text selectable and offers available actions',
    (tester) async {
      await _pumpPage(
        tester,
        dispatch: dispatch,
        size: const Size(400, 720),
        compact: true,
      );
      expect(tester.getSize(_row('imported')).height, 37);
      expect(
        tester.getTopLeft(find.text('规则命中测试器')).dy,
        greaterThan(tester.getBottomLeft(_row('catchall')).dy),
      );
      expect(find.text('顺序'), findsNothing);
      expect(find.text('策略'), findsNothing);
      await _tap(
        tester,
        find.descendant(of: _row('imported'), matching: find.text('更多')),
      );
      final selectable = find.descendant(
        of: find.byType(SelectableRegion),
        matching: find.text(_longPayload),
      );
      expect(selectable, findsOneWidget);
      expect(tester.widget<Text>(selectable).maxLines, isNull);
      expect(find.text('只读锁定'), findsOneWidget);
      expect(find.text('Auto'), findsOneWidget);
      expect(find.text('删除'), findsNothing);
      String? copied;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            copied = (call.arguments as Map)['text'] as String?;
          }
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      final rect = tester.getRect(selectable);
      final selection = await tester.startGesture(
        rect.topLeft + const Offset(1, 8),
        kind: PointerDeviceKind.mouse,
      );
      await selection.moveTo(rect.bottomRight - const Offset(1, 4));
      await selection.up();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyC);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();
      expect(copied, _longPayload);
      await _tapText(tester, '关闭');
      expect(find.byType(SelectableRegion), findsNothing);
      await _tapText(tester, 'example.net');
      expect(find.text('已启用'), findsOneWidget);
      await _tapText(tester, '上移');
      final (action, args) = calls.single;
      expect(action, 'ruleMove');
      expect(args['scope'], 'profile');
      expect(args['profileId'], 'one');
      expect(args['id'], 'suffix');
      expect(args['direction'], -1);
      await _pumpPage(
        tester,
        dispatch: dispatch,
        data: _snapshot(rules: _suffixFirst),
        size: const Size(400, 720),
        compact: true,
      );
      await tester.pumpAndSettle();
      if (find.text('关闭').evaluate().isNotEmpty) {
        await _tapText(tester, '关闭');
      }
      expect(find.byType(SelectableRegion), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'draft validates payload, uses scoped targets and dispatches trimmed content',
    (tester) async {
      await _pumpPage(tester, dispatch: dispatch, size: const Size(950, 440));
      await _tapText(tester, '新增规则');
      expect(find.text('保存至配置规则'), findsOneWidget);
      expect(
        tester.widget<SkySelect<String>>(_key('sky-rule-target')).options.keys,
        ['Proxy', 'Auto', 'DIRECT', 'REJECT'],
      );
      await _tapText(tester, '添加规则');
      expect(find.text('请输入匹配内容。'), findsOneWidget);
      expect(calls, isEmpty);
      await _tap(tester, _key('sky-rule-type'));
      await _tap(tester, _menuOption('DOMAIN'));
      final payload = _field('sky-rule-payload');
      await tester.enterText(payload, '  new.example  ');
      tester.view.viewInsets = const FakeViewPadding(bottom: 160);
      addTearDown(tester.view.resetViewInsets);
      await tester.pumpAndSettle();
      await tester.ensureVisible(_key('sky-rule-target'));
      await tester.pump();
      expect(tester.widget<EditableText>(payload).focusNode.hasFocus, isTrue);
      final target = tester.getRect(_key('sky-rule-target'));
      await tester.tapAt(target.topRight + const Offset(-2, 2));
      await tester.pump();
      tester.view.resetViewInsets();
      await tester.pumpAndSettle();
      for (final label in ['Proxy', 'Auto', 'DIRECT', 'REJECT']) {
        expect(_menuOption(label), findsOneWidget);
      }
      expect(
        tester.getBottomLeft(_menuOption('REJECT')).dy,
        lessThan(tester.getTopLeft(_key('sky-rule-target')).dy),
      );
      await _tap(tester, _menuOption('REJECT'));
      await _tapText(tester, '添加规则');
      _expectDispatch(calls.single, 'ruleAdd', {
        'scope': 'profile',
        'profileId': 'one',
        'type': 'DOMAIN',
        'payload': 'new.example',
        'target': 'REJECT',
      });
      expect(find.text('新增分流规则'), findsNothing);
      await _tapText(tester, '全局规则');
      await _tapText(tester, '新增规则');
      expect(find.text('保存至全局规则'), findsOneWidget);
      expect(
        tester.widget<SkySelect<String>>(_key('sky-rule-target')).options.keys,
        ['DIRECT', 'REJECT'],
      );
      await tester.enterText(_field('sky-rule-payload'), 'global.example');
      await _tapText(tester, '添加规则');
      _expectDispatch(calls.last, 'ruleAdd', {
        'scope': 'global',
        'profileId': null,
        'type': 'DOMAIN-SUFFIX',
        'payload': 'global.example',
        'target': 'DIRECT',
      });
    },
  );

  testWidgets('draft blocks repeated submission and keeps errors inline', (
    tester,
  ) async {
    final pending = Completer<Object?>();
    var attempts = 0;
    await _pumpPage(
      tester,
      data: _snapshot(targets: []),
      dispatch: (_, _) => switch (++attempts) {
        1 => pending.future,
        2 => {'error': '策略已不可用'},
        _ => throw StateError('request failed'),
      },
    );
    await _tapText(tester, '新增规则');
    expect(
      tester.widget<SkySelect<String>>(_key('sky-rule-target')).options.keys,
      ['DIRECT', 'REJECT'],
    );
    await tester.enterText(_field('sky-rule-payload'), 'retry.example');
    await _tapText(tester, '添加规则');
    expect(_button(tester, '添加规则').onPressed, isNull);
    expect(attempts, 1);
    pending.complete(false);
    await tester.pumpAndSettle();
    expect(find.text('操作失败，请重试。'), findsOneWidget);
    await _tapText(tester, '添加规则');
    expect(find.text('策略已不可用'), findsOneWidget);
    await _tapText(tester, '添加规则');
    expect(find.text('操作失败，请重试。'), findsOneWidget);
    expect(find.text('新增分流规则'), findsOneWidget);
    expect(
      tester.widget<EditableText>(_field('sky-rule-payload')).controller.text,
      'retry.example',
    );
  });

  testWidgets('open select survives a parent rebuilding equal options', (
    tester,
  ) async {
    String? picked;
    Widget buildSelect(List<String> targets) => WidgetsApp(
      color: const Color(0xffffffff),
      builder: (_, _) => SkyTheme(
        data: const SkyThemeData(),
        child: Overlay.wrap(
          child: Center(
            child: Wrap(
              children: [
                SkySelect<String>(
                  value: 'Proxy',
                  options: {for (final name in targets) name: name},
                  onChanged: (value) => picked = value,
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpWidget(buildSelect(['Proxy', 'Auto']));
    expect(tester.getSize(find.byType(SkySelect<String>)).width, lessThan(180));
    await _tap(tester, find.text('Proxy'));
    expect(_menuOption('Auto'), findsOneWidget);
    await tester.pumpWidget(buildSelect(['Auto', 'Proxy']));
    await tester.pumpAndSettle();
    await _tap(tester, _menuOption('Auto'));
    expect(picked, 'Auto');
  });

  testWidgets(
    'tester focuses the input and resolves rule priority, IP prefixes and exits',
    (tester) async {
      final catchall = _rules.singleWhere((rule) => rule['id'] == 'catchall');
      final lan = _rules.singleWhere((rule) => rule['id'] == 'lan');
      final rules = [
        for (final rule in _rules)
          if (rule != catchall && rule != lan) rule,
        {...catchall, 'scope': 'global'},
        lan,
      ];
      await _pumpPage(tester, dispatch: dispatch, data: _snapshot(rules: rules));
      await _tapText(tester, '规则测试');
      final editor = find.byWidgetPredicate(
        (widget) => widget is EditableText && widget.focusNode.hasFocus,
      );
      expect(editor, findsOneWidget);
      for (final (host, rule, exit) in [
        (' EXAMPLE.ORG. ', 'DOMAIN,example.org', 'HK-01'),
        ('EXAMPLE.NET', 'DOMAIN-SUFFIX,example.net', 'WireGuard 隧道'),
        ('cdn.example.net', 'DOMAIN-SUFFIX,example.net', 'WireGuard 隧道'),
        ('cdn.telemetry.example', 'DOMAIN-KEYWORD,telemetry', '拦截'),
        ('203.0.113.207', 'IP-CIDR,203.0.113.0/24', '直连'),
        ('198.51.100.7', 'IP-CIDR,198.51.100.7/32', '拦截'),
        ('2001:db8:1::1', 'IP-CIDR6,2001:db8::/32', '直连'),
        ('192.168.2.100', 'MATCH', 'HK-01'),
        ('198.51.100.8', 'MATCH', 'HK-01'),
        ('blocked.org', 'IP-CIDR：本地无法确定', '需由规则引擎判断'),
        ('other.org', 'IP-CIDR：本地无法确定', '需由规则引擎判断'),
        ('notexample.net', 'IP-CIDR：本地无法确定', '需由规则引擎判断'),
      ]) {
        await _testHost(tester, host, enter: true);
        expect(find.text('命中规则'), findsOneWidget, reason: host);
        expect(find.text(rule), findsWidgets, reason: host);
        expect(find.text(exit), findsOneWidget, reason: host);
      }
      expect(calls, isEmpty);
    },
  );

  testWidgets('tester puts global additions before imported rules and excludes them for custom profiles', (tester) async {
    final rules = <Map<String, Object?>>[
      {'id': 'imported-0', 'scope': 'profile', 'profileId': 'one', 'type': 'MATCH', 'target': 'DIRECT', 'locked': true, 'imported': true},
      {'id': 'global', 'scope': 'global', 'type': 'DOMAIN', 'payload': 'test.example', 'target': 'REJECT'},
    ];
    await _pumpPage(tester, dispatch: dispatch, data: _snapshot(rules: rules));
    await _tapText(tester, '规则测试');
    await _testHost(tester, 'test.example', enter: true);
    expect(find.text('DOMAIN,test.example'), findsWidgets);
    expect(find.text('拦截'), findsOneWidget);

    final customRules = <Map<String, Object?>>[
      {'id': 'own', 'scope': 'profile', 'profileId': 'one', 'type': 'DOMAIN', 'payload': 'other.example', 'target': 'DIRECT'},
      rules.last,
    ];
    await _pumpPage(tester, dispatch: dispatch, data: {
      ..._snapshot(rules: customRules),
      'profiles': [{'id': 'one', 'name': 'Custom', 'type': 'custom'}],
    });
    await _tapText(tester, '规则测试');
    await _testHost(tester, 'test.example', enter: true);
    expect(find.text('默认主策略组'), findsOneWidget);
    expect(find.text('拦截'), findsNothing);
  });

  testWidgets('preview checks global additions before imported rules', (tester) async {
    _size(tester);
    await tester.pumpWidget(const ProviderScope(child: SkyPreviewApp()));
    await _openRouting(tester, 'preview-profile');
    await _tapText(tester, '规则测试');
    await _testHost(tester, '192.168.2.100', enter: true);
    expect(find.text('IP-CIDR,192.168.0.0/16'), findsWidgets);
    expect(find.text('直连'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'tester falls back to the main group and terminates group cycles',
    (tester) async {
      await _pumpPage(
        tester,
        dispatch: dispatch,
        data: _snapshot(
          rules: const [
            {
              'id': 'cycle',
              'scope': 'global',
              'type': 'DOMAIN',
              'payload': 'loop.example',
              'target': 'Loop A',
            },
          ],
        ),
      );
      await _testHost(tester, 'unmatched.example');
      expect(find.text('默认主策略组'), findsOneWidget);
      expect(find.text('HK-01'), findsOneWidget);
      await _testHost(tester, 'loop.example');
      expect(find.text('Loop A'), findsOneWidget);
      expect(find.text('暂无出站'), findsOneWidget);
    },
  );

  testWidgets(
    'SkyNativeView navigation mounts routing from a WidgetsApp builder',
    (tester) async {
      _size(tester);
      await tester.pumpWidget(
        WidgetsApp(
          color: const Color(0xffffffff),
          builder: (_, _) => ProviderScope(
            child: SkyNativeView(
              snapshotOverride: _snapshot,
              onDispatchOverride: (action, args) => action == 'ruleAdd'
                  ? {'error': '当前策略不可用'}
                  : dispatch(action, args),
            ),
          ),
        ),
      );
      expect(find.byType(SkyRoutingPage), findsNothing);
      await _openRouting(tester, 'one');
      expect(find.byType(SkyRoutingPage), findsOneWidget);
      expect(find.text('规则命中测试器'), findsOneWidget);
      expect(find.text('共 5 条'), findsOneWidget);
      await _tapText(tester, '规则测试');
      final focusedTester = find.byWidgetPredicate(
        (widget) => widget is EditableText && widget.focusNode.hasFocus,
      );
      expect(focusedTester, findsOneWidget);
      expect(focusedTester.hitTestable(), findsOneWidget);
      await _tapText(tester, '新增规则');
      await tester.enterText(_field('sky-rule-payload'), 'native.example');
      await _tapText(tester, '添加规则');
      expect(find.text('当前策略不可用'), findsOneWidget);
      expect(find.text('新增分流规则'), findsOneWidget);
    },
  );

  testWidgets('preview keeps both draft menus open across traffic updates', (
    tester,
  ) async {
    _size(tester);
    await tester.pumpWidget(const ProviderScope(child: SkyPreviewApp()));
    await _openRouting(tester, 'preview-profile');
    await _tapText(tester, '新增规则');
    expect(find.text('新增分流规则'), findsOneWidget);
    await _tap(tester, _key('sky-rule-type'));
    await tester.pump(const Duration(seconds: 2));
    await tester.pump();
    await _tap(tester, _menuOption('DOMAIN-KEYWORD'));
    final payload = _field('sky-rule-payload');
    await tester.enterText(payload, 'preview-keyword');
    await tester.pump();
    expect(tester.widget<EditableText>(payload).focusNode.hasFocus, isTrue);
    final target = _key('sky-rule-target');
    final pill = tester.getRect(target);
    final label = tester.getRect(
      find.descendant(of: target, matching: find.text('Proxy')),
    );
    final chevron = tester.getRect(
      find.descendant(of: target, matching: find.byType(AnimatedRotation)),
    );
    expect(pill.right - chevron.right, closeTo(label.left - pill.left, 1));
    expect(chevron.center.dy, closeTo(label.center.dy, 1));
    await tester.tap(target, kind: PointerDeviceKind.mouse);
    await tester.pump();
    await tester.pump(const Duration(seconds: 2));
    await tester.pump();
    for (final label in ['Proxy', 'Auto', 'DIRECT', 'REJECT']) {
      expect(_menuOption(label), findsOneWidget);
    }
    await _tap(tester, _menuOption('Auto'));
    await _tapText(tester, '添加规则');
    expect(find.text('新增分流规则'), findsNothing);
    final rule = _row('preview-rule-1');
    for (final label in ['DOMAIN-KEYWORD', 'preview-keyword', 'Auto']) {
      expect(
        find.descendant(of: rule, matching: find.text(label)),
        findsOneWidget,
      );
    }
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('preview adds, toggles, reorders, deletes and tests a rule', (
    tester,
  ) async {
    _size(tester);
    await tester.pumpWidget(const ProviderScope(child: SkyPreviewApp()));
    await _openRouting(tester, 'preview-profile');
    await _tapText(tester, '全局规则');
    await _tapText(tester, '新增规则');
    await tester.enterText(_field('sky-rule-payload'), 'preview.test');
    await _tapText(tester, '添加规则');
    const id = 'preview-rule-1';
    final rule = _row(id, scope: 'global');
    final existing = _row('private-net', scope: 'global');
    expect(
      tester.getTopLeft(rule).dy,
      lessThan(tester.getTopLeft(existing).dy),
    );
    await _tap(tester, _key('sky-rule-下移-$id'));
    expect(
      tester.getTopLeft(rule).dy,
      greaterThan(tester.getTopLeft(existing).dy),
    );
    await _tap(tester, _key('sky-rule-上移-$id'));
    expect(
      tester.getTopLeft(rule).dy,
      lessThan(tester.getTopLeft(existing).dy),
    );
    final toggle = find.descendant(of: rule, matching: find.byType(SkySwitch));
    await _tap(tester, toggle);
    expect(_switch(tester, id).value, isFalse);
    await _testHost(tester, 'www.preview.test');
    expect(find.text('DOMAIN-SUFFIX,preview.test'), findsNothing);
    await _tap(tester, toggle);
    expect(_switch(tester, id).value, isTrue);
    await _testHost(tester, 'www.preview.test');
    expect(find.text('DOMAIN-SUFFIX,preview.test'), findsOneWidget);
    await _tap(tester, _key('sky-rule-删除-$id'));
    expect(rule, findsNothing);
    expect(find.text('DOMAIN-SUFFIX,preview.test'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    expect(tester.takeException(), isNull);
  });
}
