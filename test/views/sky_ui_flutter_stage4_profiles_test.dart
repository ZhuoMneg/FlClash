import 'package:fl_clash/sky_preview_main.dart';
import 'package:fl_clash/views/sky_ui/flutter/models/sky_snapshot.dart';
import 'package:fl_clash/views/sky_ui/flutter/pages/sky_profiles_page.dart';
import 'package:fl_clash/views/sky_ui/flutter/sky_native_view.dart';
import 'package:fl_clash/views/sky_ui/flutter/tokens/sky_theme.dart';
import 'package:fl_clash/views/sky_ui/flutter/widgets/sky_button.dart';
import 'package:fl_clash/views/sky_ui/flutter/widgets/sky_progress.dart';
import 'package:fl_clash/views/sky_ui/flutter/widgets/sky_toast.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

const _yaml =
    '# Example\nmixed-port: 7890\nmode: rule\nproxies:\n  - name: Proxy\n';
const _actions = [
  'profileSelect',
  'profileUpdate',
  'profileUpdateAll',
  'profilePreview',
  'profileImportUrl',
  'profileImportFile',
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

Future<void> _openImport(WidgetTester tester) async {
  await tester.tap(_key('sky-profiles-import'));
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
    if (action == 'profilePreview') {
      return {'id': args['id'], 'name': 'Main', 'yaml': _yaml};
    }
    return true;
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
}
