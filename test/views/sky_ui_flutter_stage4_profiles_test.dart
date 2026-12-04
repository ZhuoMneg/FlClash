import 'package:fl_clash/sky_preview_main.dart';
import 'package:fl_clash/views/sky_ui/flutter/models/sky_snapshot.dart';
import 'package:fl_clash/views/sky_ui/flutter/pages/sky_profiles_page.dart';
import 'package:fl_clash/views/sky_ui/flutter/pages/sky_routing_page.dart';
import 'package:fl_clash/views/sky_ui/flutter/sky_native_view.dart';
import 'package:fl_clash/views/sky_ui/flutter/tokens/sky_theme.dart';
import 'package:fl_clash/views/sky_ui/flutter/widgets/sky_button.dart';
import 'package:fl_clash/views/sky_ui/flutter/widgets/sky_input.dart';
import 'package:fl_clash/views/sky_ui/flutter/widgets/sky_overlay.dart';
import 'package:fl_clash/views/sky_ui/flutter/widgets/sky_progress.dart';
import 'package:fl_clash/views/sky_ui/flutter/widgets/sky_switch.dart';
import 'package:fl_clash/views/sky_ui/flutter/widgets/sky_toast.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

const _yaml =
    '# Example\nmixed-port: 7890\nmode: rule\nproxies:\n  - name: Proxy\n';
const _fullUrl = 'https://example.org/main?token=entire%2Btoken&format=yaml';
const _actions = [
  'profileSelect',
  'profileUpdate',
  'profileUpdateAll',
  'profilePreview',
  'profileImportUrl',
  'profileImportFile',
  'profileDetail',
  'profileExtendDetail',
  'profileSetScript',
  'profileEdit',
  'profileCopyLink',
  'profileGetUrl',
  'profileExport',
  'profileDelete',
];

Finder _key(String key) => find.byKey(ValueKey(key));

Finder _field(String key) =>
    find.descendant(of: _key(key), matching: find.byType(EditableText));

Map<String, Object?> _snapshot({bool updating = false}) => {
  'actions': _actions,
  'activeProfileId': 'one',
  'tunnel': {'profileId': 'one', 'config': <String, Object?>{}},
  'profiles': [
    {
      'id': 'one',
      'name': 'Main',
      'type': 'url',
      'url': 'https://example.org/main',
      'used': 1073741824,
      'total': 2147483648,
      'nodes': 42,
      'updated': '2026-12-03',
      'expire': '2027-03-18',
    },
    {
      'id': 'two',
      'name': 'Backup',
      'type': 'url',
      'url': 'https://example.org/backup',
      'updating': updating,
    },
    {
      'id': 'local',
      'name': 'Local',
      'type': 'file',
      'ageEncrypted': true,
      'nodes': 12,
    },
  ],
};

void _size(WidgetTester tester) {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(1280, 960);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
}

Future<void> _pumpPage(
  WidgetTester tester,
  Map<String, Object?> data,
  SkyProfilesDispatch dispatch,
) async {
  _size(tester);
  await tester.pumpWidget(
    WidgetsApp(
      color: const Color(0xffffffff),
      builder: (_, _) => SkyTheme(
        data: const SkyThemeData(),
        child: SkyToastOverlay(
          child: Overlay(
            key: UniqueKey(),
            initialEntries: [
              OverlayEntry(
                builder: (_) => SingleChildScrollView(
                  child: SkyProfilesPage(
                    snapshot: SkySnapshotData.fromMap(data),
                    onDispatch: dispatch,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

Future<void> _openYaml(WidgetTester tester) async {
  await tester.tap(_key('sky-profile-yaml-one'));
  await tester.pumpAndSettle();
}

Future<void> _pumpLivePage(
  WidgetTester tester,
  ValueNotifier<Map<String, Object?>> data,
  SkyProfilesDispatch dispatch, {
  Listenable? scriptChanges,
}) async {
  _size(tester);
  await tester.pumpWidget(
    WidgetsApp(
      color: const Color(0xffffffff),
      builder: (_, _) => SkyTheme(
        data: const SkyThemeData(),
        child: SkyToastOverlay(
          child: Overlay.wrap(
            child: ValueListenableBuilder<Map<String, Object?>>(
              valueListenable: data,
              builder: (_, value, _) => SingleChildScrollView(
                child: SkyProfilesPage(
                  snapshot: SkySnapshotData.fromMap(value),
                  onDispatch: dispatch,
                  scriptChanges: scriptChanges,
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

Future<void> _openImport(WidgetTester tester) async {
  await tester.tap(_key('sky-profiles-import'));
  await tester.pumpAndSettle();
}

Future<void> _openMenu(WidgetTester tester, String id) async {
  await tester.tap(
    _key(id),
    buttons: kSecondaryMouseButton,
    kind: PointerDeviceKind.mouse,
  );
  await tester.pumpAndSettle();
}

Future<void> _selectMenuItem(WidgetTester tester, String label) async {
  await tester.tap(find.text(label));
  await tester.pumpAndSettle();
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

  Future<Object?> dispatch(String action, Map<String, Object?> args) async {
    calls.add((action, args));
    return switch (action) {
      'profilePreview' => {'id': args['id'], 'name': 'Main', 'yaml': _yaml},
      'profileDetail' => <String, Object?>{
        'id': args['id'],
        'name': 'Editable Main',
        'type': 'url',
        'url': _fullUrl,
        'autoUpdate': true,
        'autoUpdateMinutes': 60,
        'ageSecretKey': 'mock-age-key',
      },
      'profileCopyLink' => _fullUrl,
      'profileGetUrl' => {'url': _fullUrl},
      _ => true,
    };
  }

  testWidgets('renders empty, configured and updating states', (tester) async {
    await _pumpPage(tester, const {}, dispatch);
    expect(find.text('暂无配置'), findsOneWidget);
    expect(find.text('请导入订阅链接或本地 YAML 配置文件'), findsOneWidget);
    expect(activeProfile(SkySnapshotData.empty), isNull);

    await _pumpPage(tester, _snapshot(updating: true), dispatch);
    expect(find.text('当前生效 Main'), findsOneWidget);
    expect(find.text('已绑定 WG'), findsOneWidget);
    expect(find.text('未绑定 WG'), findsNWidgets(2));
    expect(find.text('Age 加密'), findsOneWidget);
    expect(find.textContaining('1.0 GB / 2.0 GB'), findsOneWidget);
    expect(
      tester
          .widgetList<SkyProgressBar>(find.byType(SkyProgressBar))
          .map((bar) => bar.value),
      [0.5, 0, 0],
    );
    expect(find.text('本地配置文件'), findsOneWidget);
    expect(find.text('更新中'), findsOneWidget);
    for (final key in [
      'sky-profile-update-local',
      'sky-profile-update-two',
      'sky-profiles-update-all',
    ]) {
      expect(tester.widget<SkyButton>(_key(key)).onPressed, isNull);
    }
  });

  testWidgets('dispatches profile selection and updates', (tester) async {
    await _pumpPage(tester, _snapshot(), dispatch);
    for (final (key, label) in [
      ('sky-profile-use-two', '设为活动'),
      ('sky-profile-update-two', '更新'),
      ('sky-profile-yaml-two', '查看 YAML'),
    ]) {
      final button = _key(key);
      final text = find.descendant(of: button, matching: find.text(label));
      expect(tester.widget<SkyButton>(button).icon, isNull);
      expect(tester.getSize(button).width, greaterThanOrEqualTo(64));
      expect(tester.getCenter(text), tester.getCenter(button));
      final style = DefaultTextStyle.of(tester.element(text)).style;
      expect(style.height, 1.2);
      expect(style.leadingDistribution, TextLeadingDistribution.even);
    }
    expect(
      tester.widget<SkyButton>(_key('sky-profiles-update-all')).icon,
      isNotNull,
    );
    expect(
      tester.widget<SkyButton>(_key('sky-profiles-import')).icon,
      isNotNull,
    );
    await tester.tap(_key('sky-profile-use-two'));
    await tester.tap(_key('sky-profile-update-two'));
    await tester.tap(_key('sky-profiles-update-all'));
    expect(calls.map((call) => call.$1), [
      'profileSelect',
      'profileUpdate',
      'profileUpdateAll',
    ]);
    expect(calls.map((call) => call.$2), [
      {'id': 'two'},
      {'id': 'two'},
      {},
    ]);
    await _openYaml(tester);
    expect(calls.last.$1, 'profilePreview');
    expect(calls.last.$2, {'id': 'one'});
    final close = _key('sky-yaml-close');
    expect(
      tester.getCenter(
        find.descendant(of: close, matching: find.byType(CustomPaint)),
      ),
      tester.getCenter(close),
    );
  });

  testWidgets('offers only applicable secondary actions', (tester) async {
    await _pumpPage(tester, _snapshot(updating: true), dispatch);
    await _openMenu(tester, 'two');
    expect(find.text('编辑配置'), findsNothing);

    await _openMenu(tester, 'one');
    final menu = find.ancestor(
      of: find.text('编辑配置'),
      matching: find.byType(CustomSingleChildLayout),
    );
    expect(
      tester
          .widgetList<Text>(
            find.descendant(of: menu, matching: find.byType(Text)),
          )
          .map((item) => item.data),
      ['编辑配置', '扩展', '复制订阅链接', '二维码', '导出文件', '删除配置'],
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('编辑配置'), findsNothing);

    await _openMenu(tester, 'local');
    expect(find.text('编辑配置'), findsOneWidget);
    expect(find.text('导出文件'), findsOneWidget);
    expect(find.text('删除配置'), findsOneWidget);
    expect(find.text('复制订阅链接'), findsNothing);
    expect(find.text('二维码'), findsNothing);
    await tester.tapAt(const Offset(8, 8));
    await tester.pumpAndSettle();
    expect(find.text('编辑配置'), findsNothing);
    expect(calls, isEmpty);
  });

  testWidgets('active profile extension loads scripts and tracks rules', (
    tester,
  ) async {
    final data = ValueNotifier<Map<String, Object?>>({
      ..._snapshot(),
      'rules': <Map<String, Object?>>[],
    });
    addTearDown(data.dispose);
    await _pumpLivePage(tester, data, (action, args) async {
      calls.add((action, args));
      if (action == 'profileExtendDetail') {
        return {
          'scriptId': 1,
          'scripts': [
            {'id': 1, 'label': 'Script one'},
            {'id': '2', 'label': 'Script two'},
          ],
        };
      }
      return true;
    });
    await _openMenu(tester, 'one');
    expect(find.text('扩展'), findsOneWidget);
    await _selectMenuItem(tester, '扩展');
    expect(calls.first.$1, 'profileExtendDetail');
    expect(calls.first.$2, {'id': 'one'});
    expect(find.byType(SkyRoutingPage), findsOneWidget);
    expect(
      tester.widget<SkySelect<String>>(_key('sky-profile-script')).value,
      '1',
    );
    await tester.tap(_key('sky-profile-script'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Script two').last);
    await tester.pumpAndSettle();
    expect(calls.last.$1, 'profileSetScript');
    expect(calls.last.$2, {'id': 'one', 'scriptId': '2'});

    data.value = {
      ...data.value,
      'rules': [
        {
          'id': 'live',
          'scope': 'profile',
          'profileId': 'one',
          'type': 'DOMAIN',
          'payload': 'live.example',
          'target': 'DIRECT',
        },
      ],
    };
    await tester.pumpAndSettle();
    expect(find.text('live.example'), findsOneWidget);
  });

  testWidgets('inactive profile extension activates before showing rules', (
    tester,
  ) async {
    final data = ValueNotifier<Map<String, Object?>>(_snapshot());
    addTearDown(data.dispose);
    await _pumpLivePage(tester, data, (action, args) async {
      calls.add((action, args));
      if (action == 'profileExtendDetail') {
        return {'scriptId': null, 'scripts': <Object?>[]};
      }
      if (action == 'profileSelect') {
        data.value = {...data.value, 'activeProfileId': args['id']};
      }
      return true;
    });
    await _openMenu(tester, 'two');
    await _selectMenuItem(tester, '扩展');
    expect(_key('sky-profile-script'), findsOneWidget);
    expect(find.byType(SkyRoutingPage), findsNothing);
    expect(find.textContaining('设为活动配置后'), findsOneWidget);
    await tester.tap(_key('sky-profile-extend-activate'));
    await tester.pumpAndSettle();
    expect(calls.last.$1, 'profileSelect');
    expect(calls.last.$2, {'id': 'two'});
    expect(find.byType(SkyRoutingPage), findsOneWidget);
  });

  testWidgets('custom profile extension does not offer scripts', (tester) async {
    final calls = <String>[];
    final data = _snapshot();
    final profiles = (data['profiles']! as List).cast<Map<String, Object?>>();
    final custom = {...profiles.first, 'type': 'custom'};
    await _pumpPage(tester, {...data, 'profiles': [custom, ...profiles.skip(1)]}, (action, args) async {
      calls.add(action);
      return null;
    });
    await tester.pumpAndSettle();
    await _openMenu(tester, 'one');
    await _selectMenuItem(tester, '扩展');
    expect(_key('sky-profile-script'), findsNothing);
    expect(calls, isNot(contains('profileExtendDetail')));
  });

  testWidgets(
    'extension refreshes scripts on catalog changes and handles saves',
    (tester) async {
      final data = ValueNotifier<Map<String, Object?>>(_snapshot());
      final scriptChanges = ValueNotifier(0);
      addTearDown(data.dispose);
      addTearDown(scriptChanges.dispose);
      String? selected = '1';
      var scripts = <Map<String, Object?>>[
        {'id': '1', 'label': 'Script one'},
        {'id': '2', 'label': 'Script two'},
      ];
      var failSave = true;
      await _pumpLivePage(tester, data, (action, args) async {
        calls.add((action, args));
        if (action == 'profileExtendDetail') {
          return {'scriptId': selected, 'scripts': scripts};
        }
        if (action == 'profileSetScript') {
          if (failSave) return {'error': '保存失败'};
          selected = args['scriptId'] as String?;
        }
        return true;
      }, scriptChanges: scriptChanges);
      await _openMenu(tester, 'one');
      await _selectMenuItem(tester, '扩展');

      SkySelect<String> select() =>
          tester.widget<SkySelect<String>>(_key('sky-profile-script'));
      Future<void> pick(String label) async {
        await tester.tap(_key('sky-profile-script'));
        await tester.pumpAndSettle();
        await tester.tap(find.text(label).last);
        await tester.pumpAndSettle();
      }

      data.value = {
        ...data.value,
        'traffic': {'up': 42},
      };
      await tester.pumpAndSettle();
      expect(
        calls.where((call) => call.$1 == 'profileExtendDetail'),
        hasLength(1),
      );
      await pick('Script two');
      expect(find.text('保存失败'), findsOneWidget);
      expect(select().value, '1');
      failSave = false;
      await pick('无');
      expect(calls.last.$1, 'profileSetScript');
      expect(calls.last.$2, {'id': 'one', 'scriptId': null});
      expect(select().value, '');
      await pick('Script one');
      expect(select().value, '1');

      scripts = [
        {'id': '2', 'label': 'Script two'},
        {'id': '3', 'label': 'Script three'},
      ];
      scriptChanges.value++;
      await tester.pumpAndSettle();
      expect(
        calls.where((call) => call.$1 == 'profileExtendDetail'),
        hasLength(2),
      );
      expect(select().value, '');
      expect(select().options, {
        '': '无',
        '2': 'Script two',
        '3': 'Script three',
      });
    },
  );

  testWidgets('fits the context menu within the overlay edges', (tester) async {
    var selected = false;
    await _pumpPage(tester, _snapshot(), dispatch);
    final context = tester.element(find.byType(SkyProfilesPage));
    final menu = showSkyContextMenu(
      context: context,
      globalPosition: const Offset(1278, 958),
      items: [
        SkyContextMenuItem(
          key: const ValueKey('disabled-menu-item'),
          label: '不可用',
          enabled: false,
          onSelected: () => selected = true,
        ),
      ],
    );
    await tester.pumpAndSettle();
    final item = _key('disabled-menu-item');
    final rect = tester.getRect(item);
    expect(rect.left, greaterThanOrEqualTo(8));
    expect(rect.top, greaterThanOrEqualTo(8));
    expect(rect.right, lessThanOrEqualTo(1272));
    expect(rect.bottom, lessThanOrEqualTo(952));
    await tester.tap(item);
    await tester.pumpAndSettle();
    expect(selected, isFalse);
    expect(item, findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    await menu;
  });

  testWidgets('prefills profile edit, validates inputs and submits', (
    tester,
  ) async {
    var failSave = true;
    await _pumpPage(tester, _snapshot(), (action, args) async {
      final result = await dispatch(action, args);
      if (action == 'profileEdit' && failSave) return {'error': '保存失败'};
      return result;
    });
    await _openMenu(tester, 'one');
    await _selectMenuItem(tester, '编辑配置');
    String value(String key) =>
        tester.widget<EditableText>(_field(key)).controller.text;
    expect(value('sky-edit-name'), 'Editable Main');
    expect(value('sky-edit-url'), _fullUrl);
    expect(value('sky-edit-minutes'), '60');
    expect(value('sky-edit-age-key'), isEmpty);
    await tester.tap(find.byType(SkySwitch).first);
    await tester.pumpAndSettle();
    expect(_field('sky-edit-minutes'), findsNothing);
    await tester.tap(find.byType(SkySwitch).first);
    await tester.pumpAndSettle();
    expect(value('sky-edit-minutes'), '60');

    await tester.enterText(_field('sky-edit-name'), ' ');
    await _selectMenuItem(tester, '保存');
    expect(find.text('请输入配置名称。'), findsOneWidget);
    await tester.enterText(_field('sky-edit-name'), 'Renamed');
    await tester.enterText(_field('sky-edit-url'), 'file:///config.yaml');
    await _selectMenuItem(tester, '保存');
    expect(find.text('请输入有效的 HTTP 或 HTTPS 订阅链接。'), findsOneWidget);
    await tester.enterText(_field('sky-edit-url'), _fullUrl);
    await tester.enterText(_field('sky-edit-minutes'), '0');
    await _selectMenuItem(tester, '保存');
    expect(find.text('自动更新间隔必须为正整数。'), findsOneWidget);
    expect(calls.map((call) => call.$1), ['profileDetail']);

    await tester.enterText(_field('sky-edit-minutes'), '90');
    await _selectMenuItem(tester, '保存');
    expect(find.text('保存失败'), findsOneWidget);
    failSave = false;
    await _selectMenuItem(tester, '保存');
    expect(calls.last.$1, 'profileEdit');
    expect(calls.last.$2['id'], 'one');
    expect(calls.last.$2['name'], 'Renamed');
    expect(calls.last.$2['autoUpdateMinutes'], 90);
    expect(calls.last.$2.containsKey('ageSecretKey'), isFalse);
    expect(find.text('已保存配置'), findsOneWidget);
    expect(find.text('保存'), findsNothing);
  });

  testWidgets('copies the full URL and confirms with a toast', (tester) async {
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
    _size(tester);
    await tester.pumpWidget(
      WidgetsApp(
        color: const Color(0xffffffff),
        builder: (_, _) => ProviderScope(
          child: SkyNativeView(
            snapshotOverride: _snapshot,
            onDispatchOverride: dispatch,
          ),
        ),
      ),
    );
    await tester.tap(_key('sky-nav-profiles'));
    await tester.pumpAndSettle();
    await _openMenu(tester, 'one');
    await _selectMenuItem(tester, '复制订阅链接');
    expect(calls.single.$1, 'profileCopyLink');
    expect(calls.single.$2, {'id': 'one'});
    expect(copied, _fullUrl);
    expect(find.text('已复制订阅链接'), findsOneWidget);
    expect(find.text(_fullUrl), findsNothing);
  });

  testWidgets('renders QR and dispatches export for the chosen profile', (
    tester,
  ) async {
    await _pumpPage(tester, _snapshot(), dispatch);
    await _openMenu(tester, 'one');
    await _selectMenuItem(tester, '二维码');
    expect(calls.single.$1, 'profileGetUrl');
    expect(calls.single.$2, {'id': 'one'});
    expect(
      tester.widget<CustomPaint>(_key('sky-profile-qr')).painter,
      isNotNull,
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    await _openMenu(tester, 'local');
    await _selectMenuItem(tester, '导出文件');
    expect(calls.last.$1, 'profileExport');
    expect(calls.last.$2, {'id': 'local'});
  });

  testWidgets('explains when the subscription link cannot fit a QR code', (
    tester,
  ) async {
    await _pumpPage(
      tester,
      _snapshot(),
      (_, _) async => {'url': 'https://example.org/${'a' * 5000}'},
    );
    await _openMenu(tester, 'one');
    await _selectMenuItem(tester, '二维码');
    expect(find.text('订阅链接过长，无法生成二维码。'), findsOneWidget);
    expect(_key('sky-profile-qr'), findsNothing);
  });

  testWidgets('requires confirmation before dispatching delete', (
    tester,
  ) async {
    await _pumpPage(tester, _snapshot(), dispatch);
    await _openMenu(tester, 'one');
    await _selectMenuItem(tester, '删除配置');
    expect(find.text('确定删除「Main」吗？'), findsOneWidget);
    expect(calls, isEmpty);
    final button = find.ancestor(
      of: find.text('删除'),
      matching: find.byType(SkyButton),
    );
    expect(tester.widget<SkyButton>(button).variant, SkyButtonVariant.danger);
    await _selectMenuItem(tester, '取消');
    expect(calls, isEmpty);
    expect(find.text('确定删除「Main」吗？'), findsNothing);

    await _openMenu(tester, 'one');
    await _selectMenuItem(tester, '删除配置');
    await _selectMenuItem(tester, '删除');
    expect(calls.single.$1, 'profileDelete');
    final args = calls.single.$2;
    expect(args['id'], 'one');
    expect(args['expectedProfile'], isA<Map>().having((m) => m.isNotEmpty, 'isNotEmpty', isTrue));
    expect(find.text('已删除配置'), findsOneWidget);
    expect(find.text('删除'), findsNothing);
  });

  testWidgets('searches, navigates, copies and closes YAML', (tester) async {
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
    await _pumpPage(tester, _snapshot(), dispatch);
    await _openYaml(tester);
    expect(_key('sky-yaml-code'), findsOneWidget);
    expect(find.text('6 行'), findsOneWidget);
    final keyLine = tester.widget<Text>(find.text('mixed-port: 7890'));
    final tokens = (keyLine.textSpan! as TextSpan).children!.cast<TextSpan>();
    expect(tokens.first.text, 'mixed-port');
    expect(tokens.first.style!.color, const SkyThemeData().accentInk);
    expect(tokens.last.text, '7890');
    expect(tokens.last.style!.color, const SkyThemeData().warn);
    await tester.enterText(_field('sky-yaml-search'), 'PROXY');
    await tester.pump();
    expect(find.text('1 / 1'), findsOneWidget);
    await tester.enterText(_field('sky-yaml-search'), 'e');
    await tester.pump();
    expect(find.text('1 / 7'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(find.text('2 / 7'), findsOneWidget);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.pump();
    expect(find.text('1 / 7'), findsOneWidget);
    await tester.tap(_key('sky-yaml-next'));
    await tester.pump();
    expect(find.text('2 / 7'), findsOneWidget);
    await tester.tap(_key('sky-yaml-prev'));
    await tester.pump();
    expect(find.text('1 / 7'), findsOneWidget);
    await tester.tap(_key('sky-yaml-copy'));
    await tester.pump();
    expect(copied, _yaml);
    expect(find.text('已复制 YAML'), findsOneWidget);
    await tester.tap(_key('sky-yaml-close'));
    await tester.pumpAndSettle();
    expect(_key('sky-yaml-code'), findsNothing);

    await _openYaml(tester);
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    expect(_key('sky-yaml-code'), findsNothing);

    await _openYaml(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(_key('sky-yaml-code'), findsNothing);
  });

  testWidgets('validates URL, imports and handles a local file', (
    tester,
  ) async {
    await _pumpPage(tester, _snapshot(), dispatch);
    await _openImport(tester);
    await tester.enterText(_field('sky-import-url'), 'file:///config.yaml');
    await tester.tap(_key('sky-import-submit'));
    await tester.pump();
    expect(_key('sky-import-error'), findsOneWidget);
    expect(calls, isEmpty);

    await tester.enterText(_field('sky-import-name'), 'New profile');
    await tester.enterText(_field('sky-import-url'), 'https://example.org/sub');
    await tester.tap(_key('sky-import-submit'));
    await tester.pumpAndSettle();
    expect(calls.single.$1, 'profileImportUrl');
    expect(calls.single.$2, {
      'name': 'New profile',
      'url': 'https://example.org/sub',
    });
    expect(_key('sky-import-submit'), findsNothing);

    await _openImport(tester);
    await tester.tap(_key('sky-import-file-btn'));
    await tester.pumpAndSettle();
    expect(calls.last.$1, 'profileImportFile');
    expect(calls.last.$2, isEmpty);
    expect(_key('sky-import-file-btn'), findsNothing);
  });

  testWidgets('imports directly when only local files are supported', (
    tester,
  ) async {
    await _pumpPage(tester, {
      ..._snapshot(),
      'actions': ['profileImportFile'],
    }, dispatch);
    await tester.tap(_key('sky-profiles-import'));
    await tester.pumpAndSettle();
    expect(calls.single.$1, 'profileImportFile');
    expect(calls.single.$2, isEmpty);
    expect(find.text('导入订阅配置'), findsNothing);
  });

  testWidgets('reveals a distant YAML match in a narrow drawer', (
    tester,
  ) async {
    final last = '  - ${List.filled(24, 'wide').join('-')}-needle';
    final yaml = ['# needle', ...List.filled(80, '# note'), last].join('\n');
    await _pumpPage(tester, _snapshot(), (_, _) async => {'yaml': yaml});
    tester.view.physicalSize = const Size(360, 740);
    await tester.pumpAndSettle();
    await _openYaml(tester);
    expect(find.text(last), findsNothing);
    await tester.enterText(_field('sky-yaml-search'), 'needle');
    await tester.pump();
    expect(find.text('1 / 2'), findsOneWidget);
    await tester.tap(_key('sky-yaml-next'));
    await tester.pump();
    expect(find.text('2 / 2'), findsOneWidget);
    expect(find.text(last), findsOneWidget);
    final code = _key('sky-yaml-code');
    final scroll = find.descendant(of: code, matching: find.byType(Scrollable));
    final positions = tester
        .stateList<ScrollableState>(scroll)
        .map((state) => state.position);
    expect(positions.length, 2);
    expect(positions.every((position) => position.pixels > 0), isTrue);
  });

  testWidgets('keeps import open when dispatch fails', (tester) async {
    await _pumpPage(tester, _snapshot(), (action, _) async {
      if (action == 'profileImportFile') throw StateError('Failed to read');
      return false;
    });
    await _openImport(tester);
    await tester.enterText(_field('sky-import-url'), 'https://example.org/sub');
    await tester.tap(_key('sky-import-submit'));
    await tester.pumpAndSettle();
    expect(_key('sky-import-error'), findsOneWidget);
    expect(_key('sky-import-submit'), findsOneWidget);
    await tester.tap(_key('sky-import-file-btn'));
    await tester.pumpAndSettle();
    expect(find.text('本地配置导入失败，请检查文件。'), findsOneWidget);
  });

  testWidgets('native shell opens the snapshot profiles page', (tester) async {
    _size(tester);
    await tester.pumpWidget(
      WidgetsApp(
        color: const Color(0xffffffff),
        builder: (_, _) => ProviderScope(
          child: SkyNativeView(
            snapshotOverride: _snapshot,
            onDispatchOverride: (action, args) => dispatch(action, args),
          ),
        ),
      ),
    );
    await tester.tap(_key('sky-nav-profiles'));
    await tester.pumpAndSettle();
    expect(find.byType(SkyProfilesPage), findsOneWidget);
    expect(find.text('当前生效 Main'), findsOneWidget);
  });

  testWidgets('preview selects, previews and imports profiles', (tester) async {
    _size(tester);
    await tester.pumpWidget(const ProviderScope(child: SkyPreviewApp()));
    await tester.tap(_key('sky-nav-profiles'));
    await tester.pump(const Duration(milliseconds: 350));
    await tester.tap(find.text('设为活动').first);
    await tester.pump();
    expect(find.text('当前生效 备用线路 · BGP'), findsOneWidget);
    await tester.tap(find.text('查看 YAML').first);
    await tester.pumpAndSettle();
    expect(_key('sky-yaml-code'), findsOneWidget);
    await tester.tap(_key('sky-yaml-close'));
    await tester.pumpAndSettle();
    await tester.tap(_key('sky-profiles-import'));
    await tester.pumpAndSettle();
    await tester.enterText(_field('sky-import-name'), 'Imported');
    await tester.enterText(_field('sky-import-url'), 'https://example.org/sub');
    await tester.tap(_key('sky-import-submit'));
    await tester.pumpAndSettle();
    expect(find.text('Imported'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    expect(tester.takeException(), isNull);
  });

  testWidgets('preview edits and deletes the active profile', (tester) async {
    _size(tester);
    await tester.pumpWidget(const ProviderScope(child: SkyPreviewApp()));
    await tester.tap(_key('sky-nav-profiles'));
    await tester.pumpAndSettle();

    await _openMenu(tester, 'preview-profile');
    await _selectMenuItem(tester, '编辑配置');
    await tester.enterText(_field('sky-edit-name'), 'Renamed preview');
    final save = find.text('保存');
    await tester.ensureVisible(save);
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(find.text('当前生效 Renamed preview'), findsOneWidget);
    expect(find.text('已保存配置'), findsOneWidget);

    await _openMenu(tester, 'preview-profile');
    await _selectMenuItem(tester, '删除配置');
    await _selectMenuItem(tester, '删除');
    expect(find.text('Renamed preview'), findsNothing);
    expect(find.text('当前生效 备用线路 · BGP'), findsOneWidget);
    expect(find.text('已删除配置'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    expect(tester.takeException(), isNull);
  });
}
