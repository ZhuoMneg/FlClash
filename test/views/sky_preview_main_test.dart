import 'package:fl_clash/sky_preview_main.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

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
}
