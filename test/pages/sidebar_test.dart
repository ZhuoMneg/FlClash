import 'package:fl_clash/common/app_ports.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/manager/app_manager.dart';
import 'package:fl_clash/manager/window_manager.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/pages/home.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/state.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/views/navigation.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/fake_desktop_window.dart';
import '../helpers/glyph_finders.dart';
import '../helpers/host_scaffold.dart';
import '../helpers/test_app.dart';

void main() {
  setUp(() {
    navigationPort = navigation;
    addTearDown(() => navigationPort = null);
  });

  testWidgets(
    'screen-size transition preserves current content and animates navigation',
    (tester) async {
      tester.view.physicalSize = const Size(1200, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final container = ProviderContainer(
        overrides: [
          navigationItemsStateProvider.overrideWithValue(
            NavigationItemsState(
              value: [
                NavigationItem(
                  glyph: AppGlyphs.dashboard,
                  label: PageLabel.dashboard,
                  builder: (_) => const _StatefulContent(),
                ),
                NavigationItem(
                  glyph: AppGlyphs.tools,
                  label: PageLabel.tools,
                  builder: (_) => const SizedBox.shrink(),
                ),
              ],
            ),
          ),
        ],
      );
      addTearDown(container.dispose);
      globalState.container = container;
      container.read(viewSizeProvider.notifier).value = const Size(1200, 800);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const TestApp(includeNavigatorKey: false, child: HomePage()),
        ),
      );
      await tester.pump();

      final sidebarBackground = find.descendant(
        of: find.byType(AppSidebarContainer),
        matching: find.byWidgetPredicate(
          (widget) => widget is Container && widget.child is Row,
        ),
      );
      final sidebarContainer = tester.widget<Container>(
        sidebarBackground.first,
      );
      final colorScheme = Theme.of(
        tester.element(find.byType(AppSidebarContainer)),
      ).colorScheme;
      expect(sidebarContainer.color, SurfaceLevel.page.colorOf(colorScheme));
      final sidebarSurfaceFinder = find
          .ancestor(
            of: find.byType(NavigationSidebar),
            matching: find.byType(Surface),
          )
          .first;
      final sidebarSurface = tester.widget<Surface>(sidebarSurfaceFinder);
      expect(sidebarSurface.color, colorScheme.appChromeSurface);
      final sidebarShape = sidebarSurface.shape! as RoundedSuperellipseBorder;
      expect(sidebarShape.side, colorScheme.cardEdge);
      expect(sidebarShape.borderRadius, AppRadius.all(32));
      final sidebarRect = tester.getRect(sidebarSurfaceFinder);
      final containerRect = tester.getRect(find.byType(AppSidebarContainer));
      expect(sidebarRect.left - containerRect.left, 18);
      expect(sidebarRect.top - containerRect.top, 14);
      expect(sidebarRect.height, 610);

      tester.view.physicalSize = const Size(1200, 400);
      container.read(viewSizeProvider.notifier).value = const Size(1200, 400);
      await tester.pump();
      expect(tester.getSize(sidebarSurfaceFinder).height, 372);
      expect(tester.takeException(), isNull);
      tester.view.physicalSize = const Size(1200, 800);
      container.read(viewSizeProvider.notifier).value = const Size(1200, 800);
      await tester.pump();

      await tester.tap(find.text('count: 0'));
      await tester.pump();
      expect(find.text('count: 1'), findsOneWidget);
      expect(find.byType(NavigationSidebar), findsOneWidget);
      expect(find.byType(FloatingNavigationBar), findsNothing);

      for (var width = 1180.0; width >= 500; width -= 20) {
        tester.view.physicalSize = Size(width, 800);
        container.read(viewSizeProvider.notifier).value = Size(width, 800);
        await tester.pump(const Duration(milliseconds: 16));
        expect(tester.takeException(), isNull, reason: 'width: $width');
      }

      expect(find.text('count: 1'), findsOneWidget);
      expect(find.byType(NavigationSidebar), findsOneWidget);
      expect(find.byType(FloatingNavigationBar), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 150));
      expect(tester.takeException(), isNull);

      final outgoingTools = find.descendant(
        of: find.byType(NavigationSidebar),
        matching: find.byGlyph(AppGlyphs.tools),
      );
      await tester.tap(outgoingTools, warnIfMissed: false);
      await tester.pump();
      expect(container.read(currentPageLabelProvider), PageLabel.dashboard);

      await tester.pump(const Duration(milliseconds: 301));
      expect(find.byType(NavigationSidebar), findsNothing);
      expect(find.byType(FloatingNavigationBar), findsOneWidget);

      tester.view.physicalSize = const Size(1200, 800);
      container.read(viewSizeProvider.notifier).value = const Size(1200, 800);
      await tester.pump();

      expect(find.text('count: 1'), findsOneWidget);
      expect(find.byType(NavigationSidebar), findsOneWidget);
      expect(find.byType(FloatingNavigationBar), findsOneWidget);

      await tester.pump(const Duration(milliseconds: 301));
      expect(find.byType(NavigationSidebar), findsOneWidget);
      expect(find.byType(FloatingNavigationBar), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  for (final brightness in Brightness.values) {
    for (final direction in TextDirection.values) {
      testWidgets(
        'sidebar blur masks the dock exterior in $brightness and $direction',
        (tester) async {
          tester.view.physicalSize = const Size(1200, 800);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);
          FakeDesktopWindow().install();

          final container = ProviderContainer(
            overrides: [
              navigationItemsStateProvider.overrideWithValue(
                NavigationItemsState(
                  value: [
                    NavigationItem(
                      glyph: AppGlyphs.dashboard,
                      label: PageLabel.dashboard,
                      builder: (_) => const SizedBox.shrink(),
                    ),
                  ],
                ),
              ),
            ],
          );
          addTearDown(container.dispose);
          globalState.container = container;
          container.read(viewSizeProvider.notifier).value = const Size(
            1200,
            800,
          );
          container.read(windowBlurProvider.notifier).value = 0.5;

          await tester.pumpWidget(
            UncontrolledProviderScope(
              container: container,
              child: TestApp(
                includeNavigatorKey: false,
                theme: ThemeData(brightness: brightness),
                homeBuilder: (child) => Directionality(
                  textDirection: direction,
                  child: Column(
                    children: [
                      const WindowHeader(),
                      Expanded(child: child),
                    ],
                  ),
                ),
                child: const HomePage(),
              ),
            ),
          );
          await tester.pumpAndSettle();

          final sidebar = find.byType(NavigationSidebar);
          final shell = find.byType(AppSidebarContainer);
          final surface = find
              .ancestor(of: sidebar, matching: find.byType(Surface))
              .first;

          void expectBackdrop({required double width, required double height}) {
            final scheme = tester.element(shell).colorScheme;
            final page = SurfaceLevel.page.colorOf(scheme);
            expect(scheme.brightness, brightness);
            expect(tester.getSize(sidebar).width, width);
            expect(
              tester.widget<Surface>(surface).color,
              scheme.appChromeSurface.withValues(alpha: 0.5),
            );
            final shape =
                tester.widget<Surface>(surface).shape!
                    as RoundedSuperellipseBorder;
            expect(shape.borderRadius, AppRadius.all(32));
            expect(shape.side, scheme.cardEdge);
            final outer = tester.getRect(shell);
            final dock = tester.getRect(surface).shift(-outer.topLeft);
            expect(dock.top, 14);
            expect(dock.height, height);
            expect(
              direction == TextDirection.ltr
                  ? dock.left
                  : outer.width - dock.right,
              18,
            );
            final bounds = Rect.fromLTRB(
              dock.left - 18,
              0,
              dock.right + 18,
              outer.height,
            );
            final corners = [
              dock.topLeft + const Offset(1, 1),
              dock.topRight + const Offset(-1, 1),
              dock.bottomLeft + const Offset(1, -1),
              dock.bottomRight + const Offset(-1, -1),
            ];
            Path? mask;
            expect(
              tester.renderObject(shell),
              paints..something((method, arguments) {
                if (method != #drawPath ||
                    (arguments[1] as Paint).color.toARGB32() !=
                        page.toARGB32()) {
                  return false;
                }
                mask = arguments[0] as Path;
                return true;
              }),
            );
            expect(mask!.getBounds(), bounds);
            for (final point in [
              ...corners,
              Offset(dock.left - 9, dock.center.dy),
              Offset(dock.right + 9, dock.center.dy),
              Offset(dock.center.dx, 7),
              Offset(dock.center.dx, outer.height - 7),
            ]) {
              expect(
                mask!.contains(point),
                isTrue,
                reason: '$point outside dock',
              );
            }
            expect(mask!.contains(dock.center), isFalse);
            expect(
              mask!.contains(dock.centerLeft + const Offset(2, 0)),
              isFalse,
            );
            final background = find
                .descendant(
                  of: shell,
                  matching: find.byWidgetPredicate(
                    (widget) => widget is Container && widget.child is Row,
                  ),
                )
                .first;
            expect(
              tester.widget<Container>(background).color,
              Colors.transparent,
            );
            expect(
              tester
                  .widget<WindowHeaderBar>(find.byType(WindowHeaderBar))
                  .backdropOpacity,
              isNull,
            );
            expect(tester.takeException(), isNull);
          }

          expectBackdrop(width: 220, height: 610);
          await tester.tap(find.byTooltip('Collapse'));
          await tester.pumpAndSettle();
          expectBackdrop(width: 48, height: 610);
          await tester.tap(find.byTooltip('Expand'));
          await tester.pumpAndSettle();
          expectBackdrop(width: 220, height: 610);

          tester.view.physicalSize = const Size(1200, 400);
          container.read(viewSizeProvider.notifier).value = const Size(
            1200,
            400,
          );
          await tester.pumpAndSettle();
          final availableHeight = tester.getSize(shell).height - 28;
          expectBackdrop(width: 220, height: availableHeight);

          container.read(windowBlurProvider.notifier).value = null;
          await tester.pumpAndSettle();
          final scheme = tester.element(shell).colorScheme;
          expect(
            tester.widget<Surface>(surface).color,
            scheme.appChromeSurface,
          );
          expect(tester.takeException(), isNull);
          container.read(windowBlurProvider.notifier).value = 0.5;
          await tester.pumpAndSettle();
          expectBackdrop(width: 220, height: availableHeight);
        },
      );
    }
  }
}

class _StatefulContent extends StatefulWidget {
  const _StatefulContent();

  @override
  State<_StatefulContent> createState() => _StatefulContentState();
}

class _StatefulContentState extends State<_StatefulContent> {
  var _count = 0;

  @override
  Widget build(BuildContext context) {
    return TestRow(
      contentPadding: const EdgeInsets.symmetric(horizontal: 16),
      leading: const SizedBox(width: 80),
      title: TextButton(
        onPressed: () {
          setState(() {
            _count++;
          });
        },
        child: Text('count: $_count'),
      ),
    );
  }
}
