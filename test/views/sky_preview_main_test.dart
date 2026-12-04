import 'package:fl_clash/sky_preview_main.dart';
import 'package:fl_clash/manager/window_manager.dart';
import 'package:fl_clash/views/sky_ui/flutter/sky_background.dart';
import 'package:fl_clash/views/sky_ui/flutter/tokens/sky_theme.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rust_api/window.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

import '../helpers/fake_desktop_window.dart';

class _FakeWindow extends SkyPreviewWindow {
  final gestures = <SkyPreviewWindowGesture>[];
  @override
  bool get supported => true;
  @override
  Future<void> initializeRuntime() async {}
  @override
  Future<void> initializeWindow() async {}
  @override
  Future<void> setCustomFrame(bool custom) async {}
  @override
  Future<void> setSize(Size size) async {}
  @override
  Future<void> setMinimumSize(Size size) async {}
  @override
  Future<void> show() async {}
  @override
  Future<void> focus() async {}
  @override
  Future<void> perform(SkyPreviewWindowGesture gesture) async {
    gestures.add(gesture);
  }
}
void main() {
  setUp(() {
    final previousStore = SharedPreferencesStorePlatform.instance;
    SharedPreferencesStorePlatform.instance =
        InMemorySharedPreferencesStore.empty();
    addTearDown(() => SharedPreferencesStorePlatform.instance = previousStore);
  });

  testWidgets('preview shows mock traffic and handles mode and power taps', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1280, 960);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(const ProviderScope(child: SkyPreviewApp()));
    await tester.pump();
    expect(find.text('运行中'), findsOneWidget);
    expect(find.text('HK-01 专线'), findsOneWidget);
    expect(find.text('104.28.210.42'), findsOneWidget);
    for (final label in ['规则', '全局', '直连']) {
      expect(find.text(label), findsOneWidget);
    }
    expect(find.textContaining('wg.example.net:51820'), findsOneWidget);
    expect(find.text('320.3 KB/s', findRichText: true), findsOneWidget);

    await tester.pump(const Duration(seconds: 1));
    expect(find.text('320.3 KB/s', findRichText: true), findsNothing);

    await tester.tap(find.text('全局'));
    await tester.pump();
    expect(find.text('所有请求使用 GLOBAL 策略组当前选择的节点。'), findsOneWidget);
    expect(find.text('JP-Tokyo 02'), findsOneWidget);

    final refresh = find.byKey(const ValueKey('sky-overview-refresh-exit'));
    await tester.tap(refresh);
    await tester.pump();
    expect(find.text('104.28.210.42'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 450));
    expect(find.text('198.51.100.77'), findsOneWidget);

    await tester.tap(refresh);
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('sky-overview-power')));
    await tester.pump();
    expect(find.text('已停止'), findsOneWidget);
    expect(find.text('0 KB/s', findRichText: true), findsNWidgets(2));

    await tester.pumpWidget(const SizedBox());
    expect(tester.takeException(), isNull);
  });
  testWidgets('ready preview uses shared frame and window actions', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1280, 820);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final window = _FakeWindow();
    var pinned = false;
    final desktop = FakeDesktopWindow((call) {
      if (call.method == 'isAlwaysOnTop') return pinned;
      if (call.method == 'setAlwaysOnTop') {
        pinned = (call.arguments as Map)['value'] as bool;
      }
      return false;
    }).install();
    await tester.pumpWidget(ProviderScope(child: SkyPreviewApp(window: window)));
    await tester.pump();
    await tester.pump();
    expect(find.byType(SkyWindowFrame), findsOneWidget);
    expect(find.byType(SkyBackground), findsOneWidget);
    final bar = tester.widget<WindowHeaderBar>(find.byType(WindowHeaderBar));
    expect(bar.transparent, isTrue);
    final provider = ProviderScope.containerOf(tester.element(find.byType(SkyWindowFrame)));
    for (final mode in SkyThemeMode.values) {
      await provider.read(skyAppearanceProvider.notifier).setTheme(mode);
      await tester.pump();
      final theme = SkyThemeData(mode: mode);
      expect(tester.widget<WindowHeaderBar>(find.byType(WindowHeaderBar)).foreground,
          theme.ink2);
      final background = find.descendant(of: find.byType(SkyBackground), matching: find.byType(ColoredBox)).first;
      expect(tester.widget<ColoredBox>(background).color, theme.bg);
    }
    expect(tester.getTopLeft(find.byType(SkyWindowFrame)).dy, 0);
    expect(tester.getTopLeft(find.byKey(const ValueKey('sky-main-scroll'))).dy,
        greaterThanOrEqualTo(bar.height));
    final actions = tester.widget<WindowHeaderActions>(find.byType(WindowHeaderActions));
    actions.onPin();
    await tester.pump();
    expect(actions.state.value.isPinned, isTrue);
    desktop.emit(WindowEvent.maximize);
    await tester.pump();
    expect(actions.state.value.isMaximized, isTrue);
    desktop.emit(WindowEvent.unmaximize);
    await tester.pump();
    expect(actions.state.value.isMaximized, isFalse);
    actions.onMinimize();
    actions.onMaximize();
    actions.onClose();
    bar.onDragStart();
    bar.onDoubleTap!();
    await tester.pump();
    expect(window.gestures, [
      SkyPreviewWindowGesture.minimize,
      SkyPreviewWindowGesture.close,
      SkyPreviewWindowGesture.drag,
    ]);
    expect(desktop.methods, contains('setAlwaysOnTop'));
    expect(desktop.methods, contains('maximize'));
    tester.view.physicalSize = const Size(380, 700);
    await tester.pump();
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    expect(tester.takeException(), isNull);
  });
}
